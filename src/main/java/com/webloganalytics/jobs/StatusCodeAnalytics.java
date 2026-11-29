package com.webloganalytics.jobs;

import com.webloganalytics.parser.ApacheLogParser;
import com.webloganalytics.parser.ApacheLogParser.ParsedLogEntry;
import java.io.IOException;
import java.util.Optional;
import org.apache.hadoop.conf.Configuration;
import org.apache.hadoop.fs.Path;
import org.apache.hadoop.io.IntWritable;
import org.apache.hadoop.io.LongWritable;
import org.apache.hadoop.io.Text;
import org.apache.hadoop.mapreduce.Job;
import org.apache.hadoop.mapreduce.Mapper;
import org.apache.hadoop.mapreduce.Reducer;
import org.apache.hadoop.mapreduce.lib.input.FileInputFormat;
import org.apache.hadoop.mapreduce.lib.output.FileOutputFormat;

/**
 * Counts HTTP response status codes in Apache/NASA access logs.
 * Host/IP values are intentionally not emitted or aggregated.
 */
public final class StatusCodeAnalytics {
    private StatusCodeAnalytics() {
        // Driver utility class.
    }

    public enum RecordCounters {
        VALID_RECORDS,
        MALFORMED_RECORDS
    }

    public static final class StatusMapper
            extends Mapper<LongWritable, Text, IntWritable, LongWritable> {
        private static final LongWritable ONE = new LongWritable(1L);
        private final IntWritable statusCode = new IntWritable();

        @Override
        protected void map(LongWritable inputOffset, Text line, Context context)
                throws IOException, InterruptedException {
            Optional<ParsedLogEntry> parsed = ApacheLogParser.parse(line.toString());
            if (parsed.isEmpty()) {
                context.getCounter(RecordCounters.MALFORMED_RECORDS).increment(1L);
                return;
            }

            context.getCounter(RecordCounters.VALID_RECORDS).increment(1L);
            statusCode.set(parsed.get().statusCode());
            context.write(statusCode, ONE);
        }
    }

    public static final class StatusReducer
            extends Reducer<IntWritable, LongWritable, IntWritable, LongWritable> {
        @Override
        protected void reduce(IntWritable statusCode, Iterable<LongWritable> counts,
                              Context context) throws IOException, InterruptedException {
            long total = 0L;
            for (LongWritable count : counts) {
                total = Math.addExact(total, count.get());
            }
            context.write(statusCode, new LongWritable(total));
        }
    }

    public static void main(String[] args) throws Exception {
        if (args.length != 2) {
            System.err.println("Usage: StatusCodeAnalytics <hdfs-input-path> <hdfs-output-path>");
            System.exit(2);
        }

        Configuration configuration = new Configuration();
        Job job = Job.getInstance(configuration, "Web Log HTTP Status Code Analytics");
        job.setJarByClass(StatusCodeAnalytics.class);
        job.setMapperClass(StatusMapper.class);
        job.setCombinerClass(StatusReducer.class);
        job.setReducerClass(StatusReducer.class);
        job.setMapOutputKeyClass(IntWritable.class);
        job.setMapOutputValueClass(LongWritable.class);
        job.setOutputKeyClass(IntWritable.class);
        job.setOutputValueClass(LongWritable.class);
        job.setNumReduceTasks(1);

        FileInputFormat.addInputPath(job, new Path(args[0]));
        FileOutputFormat.setOutputPath(job, new Path(args[1]));

        System.exit(job.waitForCompletion(true) ? 0 : 1);
    }
}
