package com.webloganalytics.jobs;

import com.webloganalytics.parser.ApacheLogParser;
import com.webloganalytics.parser.ApacheLogParser.ParsedLogEntry;
import java.io.IOException;
import java.util.Locale;
import java.util.Optional;
import java.util.regex.Pattern;
import org.apache.hadoop.conf.Configuration;
import org.apache.hadoop.fs.Path;
import org.apache.hadoop.io.LongWritable;
import org.apache.hadoop.io.Text;
import org.apache.hadoop.mapreduce.Job;
import org.apache.hadoop.mapreduce.Mapper;
import org.apache.hadoop.mapreduce.Reducer;
import org.apache.hadoop.mapreduce.lib.input.FileInputFormat;
import org.apache.hadoop.mapreduce.lib.output.FileOutputFormat;

/** Aggregates HTTP request methods without retaining client or host identifiers. */
public final class HttpMethodAnalytics {
    private static final String UNKNOWN_METHOD = "UNKNOWN";
    private static final Pattern METHOD_TOKEN = Pattern.compile(
            "[!#$%&'*+.^_`|~0-9A-Za-z-]+");

    private HttpMethodAnalytics() {
        // Driver utility class.
    }

    public enum RecordCounters {
        VALID_RECORDS,
        MALFORMED_RECORDS,
        UNKNOWN_METHOD_RECORDS,
        UNIQUE_METHODS,
        AGGREGATED_REQUESTS
    }

    /**
     * Normalizes a request method to uppercase. Missing or malformed method
     * values are grouped under UNKNOWN rather than discarded.
     */
    public static String normalizeMethod(String method) {
        if (method == null || method.isBlank()) {
            return UNKNOWN_METHOD;
        }

        String normalized = method.trim().toUpperCase(Locale.ROOT);
        if (!METHOD_TOKEN.matcher(normalized).matches()) {
            return UNKNOWN_METHOD;
        }
        return normalized;
    }

    public static final class MethodMapper
            extends Mapper<LongWritable, Text, Text, LongWritable> {
        private static final LongWritable ONE = new LongWritable(1L);
        private final Text methodKey = new Text();

        @Override
        protected void map(LongWritable inputOffset, Text line, Context context)
                throws IOException, InterruptedException {
            Optional<ParsedLogEntry> parsed = ApacheLogParser.parse(line.toString());
            if (parsed.isEmpty()) {
                context.getCounter(RecordCounters.MALFORMED_RECORDS).increment(1L);
                return;
            }

            context.getCounter(RecordCounters.VALID_RECORDS).increment(1L);
            String method = normalizeMethod(parsed.get().method());
            if (UNKNOWN_METHOD.equals(method)) {
                context.getCounter(RecordCounters.UNKNOWN_METHOD_RECORDS).increment(1L);
            }

            methodKey.set(method);
            context.write(methodKey, ONE);
        }
    }

    /** Combines local method counts before the shuffle without touching final counters. */
    public static final class MethodCombiner
            extends Reducer<Text, LongWritable, Text, LongWritable> {
        @Override
        protected void reduce(Text method, Iterable<LongWritable> counts, Context context)
                throws IOException, InterruptedException {
            context.write(method, new LongWritable(sum(counts)));
        }
    }

    public static final class MethodReducer
            extends Reducer<Text, LongWritable, Text, LongWritable> {
        @Override
        protected void reduce(Text method, Iterable<LongWritable> counts, Context context)
                throws IOException, InterruptedException {
            long total = sum(counts);
            context.write(method, new LongWritable(total));
            context.getCounter(RecordCounters.UNIQUE_METHODS).increment(1L);
            context.getCounter(RecordCounters.AGGREGATED_REQUESTS).increment(total);
        }
    }

    private static long sum(Iterable<LongWritable> counts) {
        long total = 0L;
        for (LongWritable count : counts) {
            total = Math.addExact(total, count.get());
        }
        return total;
    }

    public static void main(String[] args) throws Exception {
        if (args.length != 2) {
            System.err.println(
                    "Usage: HttpMethodAnalytics <hdfs-input-path> <hdfs-output-path>");
            System.exit(2);
        }

        Configuration configuration = new Configuration();
        Job job = Job.getInstance(configuration, "Web Log HTTP Method Analytics");
        job.setJarByClass(HttpMethodAnalytics.class);
        job.setMapperClass(MethodMapper.class);
        job.setCombinerClass(MethodCombiner.class);
        job.setReducerClass(MethodReducer.class);
        job.setMapOutputKeyClass(Text.class);
        job.setMapOutputValueClass(LongWritable.class);
        job.setOutputKeyClass(Text.class);
        job.setOutputValueClass(LongWritable.class);
        job.setNumReduceTasks(1);

        FileInputFormat.addInputPath(job, new Path(args[0]));
        FileOutputFormat.setOutputPath(job, new Path(args[1]));

        System.exit(job.waitForCompletion(true) ? 0 : 1);
    }
}
