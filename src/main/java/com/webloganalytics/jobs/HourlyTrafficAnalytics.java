package com.webloganalytics.jobs;

import com.webloganalytics.parser.ApacheLogParser;
import com.webloganalytics.parser.ApacheLogParser.ParsedLogEntry;
import java.io.IOException;
import java.time.format.DateTimeFormatter;
import java.util.Locale;
import java.util.Optional;
import org.apache.hadoop.conf.Configuration;
import org.apache.hadoop.fs.Path;
import org.apache.hadoop.io.LongWritable;
import org.apache.hadoop.io.Text;
import org.apache.hadoop.mapreduce.Job;
import org.apache.hadoop.mapreduce.Mapper;
import org.apache.hadoop.mapreduce.Reducer;
import org.apache.hadoop.mapreduce.lib.input.FileInputFormat;
import org.apache.hadoop.mapreduce.lib.output.FileOutputFormat;

/** Aggregates valid NASA access-log requests into hourly traffic buckets. */
public final class HourlyTrafficAnalytics {
    private static final DateTimeFormatter HOUR_FORMAT =
            DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:00XXX", Locale.ROOT);

    private HourlyTrafficAnalytics() {
        // Driver utility class.
    }

    public enum RecordCounters {
        VALID_RECORDS,
        MALFORMED_RECORDS,
        EMITTED_HOURLY_RECORDS,
        UNIQUE_HOUR_BUCKETS,
        AGGREGATED_REQUESTS
    }

    /**
     * Formats an hour in the timestamp's original UTC offset. The year-month-day
     * order makes Hadoop's lexicographic key sort chronological for a consistent
     * source offset, while retaining the offset recorded in the log.
     */
    public static String formatHourBucket(ParsedLogEntry entry) {
        return HOUR_FORMAT.format(entry.timestamp());
    }

    public static final class HourlyTrafficMapper
            extends Mapper<LongWritable, Text, Text, LongWritable> {
        private static final LongWritable ONE = new LongWritable(1L);
        private final Text hourKey = new Text();

        @Override
        protected void map(LongWritable inputOffset, Text line, Context context)
                throws IOException, InterruptedException {
            Optional<ParsedLogEntry> parsed = ApacheLogParser.parse(line.toString());
            if (parsed.isEmpty()) {
                context.getCounter(RecordCounters.MALFORMED_RECORDS).increment(1L);
                return;
            }

            ParsedLogEntry entry = parsed.get();
            context.getCounter(RecordCounters.VALID_RECORDS).increment(1L);
            hourKey.set(formatHourBucket(entry));
            context.write(hourKey, ONE);
            context.getCounter(RecordCounters.EMITTED_HOURLY_RECORDS).increment(1L);
        }
    }

    /** Local aggregation before the shuffle; deliberately has no output counters. */
    public static final class SumCombiner
            extends Reducer<Text, LongWritable, Text, LongWritable> {
        @Override
        protected void reduce(Text hour, Iterable<LongWritable> counts, Context context)
                throws IOException, InterruptedException {
            long total = 0L;
            for (LongWritable count : counts) {
                total = Math.addExact(total, count.get());
            }
            context.write(hour, new LongWritable(total));
        }
    }

    public static final class HourlyTrafficReducer
            extends Reducer<Text, LongWritable, Text, LongWritable> {
        @Override
        protected void reduce(Text hour, Iterable<LongWritable> counts, Context context)
                throws IOException, InterruptedException {
            long total = 0L;
            for (LongWritable count : counts) {
                total = Math.addExact(total, count.get());
            }
            context.write(hour, new LongWritable(total));
            context.getCounter(RecordCounters.UNIQUE_HOUR_BUCKETS).increment(1L);
            context.getCounter(RecordCounters.AGGREGATED_REQUESTS).increment(total);
        }
    }

    public static void main(String[] args) throws Exception {
        if (args.length != 2) {
            System.err.println(
                    "Usage: HourlyTrafficAnalytics <hdfs-input-path> <hdfs-output-path>");
            System.exit(2);
        }

        Configuration configuration = new Configuration();
        Job job = Job.getInstance(configuration, "Web Log Hourly Traffic Analytics");
        job.setJarByClass(HourlyTrafficAnalytics.class);
        job.setMapperClass(HourlyTrafficMapper.class);
        job.setCombinerClass(SumCombiner.class);
        job.setReducerClass(HourlyTrafficReducer.class);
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
