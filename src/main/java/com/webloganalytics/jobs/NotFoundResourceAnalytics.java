package com.webloganalytics.jobs;

import com.webloganalytics.parser.ApacheLogParser;
import com.webloganalytics.parser.ApacheLogParser.ParsedLogEntry;
import java.io.IOException;
import java.net.URI;
import java.net.URISyntaxException;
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

/**
 * Aggregates HTTP 404 responses by requested resource path.
 * Client host/IP data is never emitted, retained, or aggregated.
 */
public final class NotFoundResourceAnalytics {
    private NotFoundResourceAnalytics() {
        // Driver utility class.
    }

    public enum RecordCounters {
        VALID_RECORDS,
        MALFORMED_RECORDS,
        HTTP_404_RECORDS,
        COUNTED_404_RESOURCES,
        SKIPPED_404_WITHOUT_RESOURCE
    }

    /**
     * Produces a path suitable for aggregation. Query strings and fragments are
     * removed so requests for the same path are grouped together. For absolute
     * request URIs, only the raw path is retained. Percent-encoding and path
     * case are preserved; no client information is used.
     */
    public static Optional<String> normalizeResource(String resource) {
        if (resource == null || resource.isBlank()) {
            return Optional.empty();
        }

        String normalized = resource.trim();
        if (normalized.equals("-") || normalized.equals("*")) {
            return Optional.empty();
        }

        try {
            URI uri = new URI(normalized);
            if (uri.isAbsolute() && uri.getHost() != null) {
                normalized = uri.getRawPath();
                if (normalized == null || normalized.isEmpty()) {
                    normalized = "/";
                }
            }
        } catch (URISyntaxException ignored) {
            // Keep the original request target and apply conservative cleanup below.
        }

        int queryIndex = normalized.indexOf('?');
        int fragmentIndex = normalized.indexOf('#');
        int cutIndex = normalized.length();
        if (queryIndex >= 0) {
            cutIndex = Math.min(cutIndex, queryIndex);
        }
        if (fragmentIndex >= 0) {
            cutIndex = Math.min(cutIndex, fragmentIndex);
        }
        normalized = normalized.substring(0, cutIndex).trim();

        if (normalized.isEmpty() || normalized.equals("-") || normalized.equals("*")) {
            return Optional.empty();
        }
        return Optional.of(normalized);
    }

    public static final class NotFoundMapper
            extends Mapper<LongWritable, Text, Text, LongWritable> {
        private static final LongWritable ONE = new LongWritable(1L);
        private final Text resourcePath = new Text();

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
            if (!entry.isNotFound()) {
                return;
            }

            context.getCounter(RecordCounters.HTTP_404_RECORDS).increment(1L);
            Optional<String> path = normalizeResource(entry.resource());
            if (path.isEmpty()) {
                context.getCounter(RecordCounters.SKIPPED_404_WITHOUT_RESOURCE).increment(1L);
                return;
            }

            context.getCounter(RecordCounters.COUNTED_404_RESOURCES).increment(1L);
            resourcePath.set(path.get());
            context.write(resourcePath, ONE);
        }
    }

    public static final class ResourceCountReducer
            extends Reducer<Text, LongWritable, Text, LongWritable> {
        @Override
        protected void reduce(Text resourcePath, Iterable<LongWritable> counts, Context context)
                throws IOException, InterruptedException {
            long total = 0L;
            for (LongWritable count : counts) {
                total = Math.addExact(total, count.get());
            }
            context.write(resourcePath, new LongWritable(total));
        }
    }

    public static void main(String[] args) throws Exception {
        if (args.length != 2) {
            System.err.println(
                    "Usage: NotFoundResourceAnalytics <hdfs-input-path> <hdfs-output-path>");
            System.exit(2);
        }

        Configuration configuration = new Configuration();
        Job job = Job.getInstance(configuration, "Web Log HTTP 404 Resource Analytics");
        job.setJarByClass(NotFoundResourceAnalytics.class);
        job.setMapperClass(NotFoundMapper.class);
        job.setCombinerClass(ResourceCountReducer.class);
        job.setReducerClass(ResourceCountReducer.class);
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
