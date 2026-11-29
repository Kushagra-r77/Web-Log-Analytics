package com.webloganalytics.jobs;

import com.webloganalytics.parser.ApacheLogParser;
import com.webloganalytics.parser.ApacheLogParser.ParsedLogEntry;
import java.io.DataInput;
import java.io.DataOutput;
import java.io.IOException;
import java.net.URI;
import java.net.URISyntaxException;
import java.util.Optional;
import org.apache.hadoop.conf.Configuration;
import org.apache.hadoop.fs.Path;
import org.apache.hadoop.io.LongWritable;
import org.apache.hadoop.io.Text;
import org.apache.hadoop.io.Writable;
import org.apache.hadoop.mapreduce.Job;
import org.apache.hadoop.mapreduce.Mapper;
import org.apache.hadoop.mapreduce.Reducer;
import org.apache.hadoop.mapreduce.lib.input.FileInputFormat;
import org.apache.hadoop.mapreduce.lib.output.FileOutputFormat;

/** Aggregates request counts and known transferred bytes by resource path. */
public final class BandwidthAnalytics {
    private static final String UNKNOWN_RESOURCE = "[unknown-resource]";

    private BandwidthAnalytics() {
        // Driver utility class.
    }

    public enum RecordCounters {
        VALID_RECORDS,
        MALFORMED_RECORDS,
        KNOWN_BYTE_RECORDS,
        UNKNOWN_BYTE_RECORDS,
        MISSING_RESOURCE_RECORDS,
        UNIQUE_RESOURCES,
        AGGREGATED_REQUESTS
    }

    /**
     * Normalizes request targets so query strings/fragments do not split the
     * same resource into separate groups. For absolute URLs, only the path is
     * retained; host names and client identifiers are never emitted.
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
            // Same rule as NotFoundResourceAnalytics: only a real absolute URL
            // (scheme + host) is reduced to its path. A scheme-less "//dir/file"
            // typo is NOT a host, so its first directory must not be dropped.
            if (uri.isAbsolute() && uri.getHost() != null) {
                normalized = uri.getRawPath();
                if (normalized == null || normalized.isEmpty()) {
                    normalized = "/";
                }
            }
        } catch (URISyntaxException ignored) {
            // Retain the original target and apply conservative query cleanup.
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

    /** Compact value used between map, combiner, and reduce stages. */
    public static final class ResourceTrafficStats implements Writable {
        private long requestCount;
        private long knownBytes;
        private long unknownByteCount;

        public ResourceTrafficStats() {
            // Required by Hadoop's Writable serialization.
        }

        public ResourceTrafficStats(long requestCount, long knownBytes, long unknownByteCount) {
            set(requestCount, knownBytes, unknownByteCount);
        }

        public void set(long requestCount, long knownBytes, long unknownByteCount) {
            if (requestCount < 0 || knownBytes < 0 || unknownByteCount < 0) {
                throw new IllegalArgumentException("Traffic statistics cannot be negative");
            }
            this.requestCount = requestCount;
            this.knownBytes = knownBytes;
            this.unknownByteCount = unknownByteCount;
        }

        public long requestCount() {
            return requestCount;
        }

        public long knownBytes() {
            return knownBytes;
        }

        public long unknownByteCount() {
            return unknownByteCount;
        }

        @Override
        public void write(DataOutput out) throws IOException {
            out.writeLong(requestCount);
            out.writeLong(knownBytes);
            out.writeLong(unknownByteCount);
        }

        @Override
        public void readFields(DataInput in) throws IOException {
            requestCount = in.readLong();
            knownBytes = in.readLong();
            unknownByteCount = in.readLong();
            if (requestCount < 0 || knownBytes < 0 || unknownByteCount < 0) {
                throw new IOException("Invalid negative traffic statistics in Hadoop input");
            }
        }
    }

    public static final class BandwidthMapper
            extends Mapper<LongWritable, Text, Text, ResourceTrafficStats> {
        private final Text resourceKey = new Text();
        private final ResourceTrafficStats stats = new ResourceTrafficStats();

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

            Optional<String> normalizedPath = normalizeResource(entry.resource());
            String key = normalizedPath.orElse(UNKNOWN_RESOURCE);
            if (normalizedPath.isEmpty()) {
                context.getCounter(RecordCounters.MISSING_RESOURCE_RECORDS).increment(1L);
            }

            long knownBytes = entry.bytesKnown() ? entry.bytesTransferred() : 0L;
            long unknownBytes = entry.bytesKnown() ? 0L : 1L;
            context.getCounter(entry.bytesKnown()
                    ? RecordCounters.KNOWN_BYTE_RECORDS
                    : RecordCounters.UNKNOWN_BYTE_RECORDS).increment(1L);

            resourceKey.set(key);
            stats.set(1L, knownBytes, unknownBytes);
            context.write(resourceKey, stats);
        }
    }

    public static final class StatsCombiner
            extends Reducer<Text, ResourceTrafficStats, Text, ResourceTrafficStats> {
        @Override
        protected void reduce(Text resource, Iterable<ResourceTrafficStats> values, Context context)
                throws IOException, InterruptedException {
            ResourceTrafficStats total = sum(values);
            context.write(resource, total);
        }
    }

    public static final class BandwidthReducer
            extends Reducer<Text, ResourceTrafficStats, Text, Text> {
        @Override
        protected void reduce(Text resource, Iterable<ResourceTrafficStats> values, Context context)
                throws IOException, InterruptedException {
            ResourceTrafficStats total = sum(values);
            context.write(resource, new Text(total.requestCount() + "\t"
                    + total.knownBytes() + "\t" + total.unknownByteCount()));
            context.getCounter(RecordCounters.UNIQUE_RESOURCES).increment(1L);
            context.getCounter(RecordCounters.AGGREGATED_REQUESTS).increment(total.requestCount());
        }
    }

    private static ResourceTrafficStats sum(Iterable<ResourceTrafficStats> values) {
        long requests = 0L;
        long bytes = 0L;
        long unknown = 0L;
        for (ResourceTrafficStats value : values) {
            requests = Math.addExact(requests, value.requestCount());
            bytes = Math.addExact(bytes, value.knownBytes());
            unknown = Math.addExact(unknown, value.unknownByteCount());
        }
        return new ResourceTrafficStats(requests, bytes, unknown);
    }

    public static void main(String[] args) throws Exception {
        if (args.length != 2) {
            System.err.println(
                    "Usage: BandwidthAnalytics <hdfs-input-path> <hdfs-output-path>");
            System.exit(2);
        }

        Configuration configuration = new Configuration();
        Job job = Job.getInstance(configuration, "Web Log Bandwidth by Resource Analytics");
        job.setJarByClass(BandwidthAnalytics.class);
        job.setMapperClass(BandwidthMapper.class);
        job.setCombinerClass(StatsCombiner.class);
        job.setReducerClass(BandwidthReducer.class);
        job.setMapOutputKeyClass(Text.class);
        job.setMapOutputValueClass(ResourceTrafficStats.class);
        job.setOutputKeyClass(Text.class);
        job.setOutputValueClass(Text.class);
        job.setNumReduceTasks(1);

        FileInputFormat.addInputPath(job, new Path(args[0]));
        FileOutputFormat.setOutputPath(job, new Path(args[1]));

        System.exit(job.waitForCompletion(true) ? 0 : 1);
    }
}
