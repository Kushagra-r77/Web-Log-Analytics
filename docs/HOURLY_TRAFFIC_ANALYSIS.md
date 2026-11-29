# Hourly Traffic Analytics

## Purpose

This MapReduce job calculates the total number of valid HTTP access-log requests in each hour. It supports the project's traffic-pattern and load-spike analysis objective.

## Processing

1. Each input line is parsed using the shared `ApacheLogParser`.
2. Malformed records are counted separately and do not contribute to traffic totals.
3. Each valid record emits a `(hour, 1)` pair.
4. A combiner performs local summation before shuffle.
5. The reducer calculates the total requests for each hour.

The hour key uses `yyyy-MM-dd'T'HH:00XXX`, for example `1995-07-01T00:00-04:00`. The numeric date fields make keys sort chronologically for a consistent source offset. The original timestamp offset is retained; timestamps are not silently converted to another timezone.

No host/IP field is emitted or used in aggregation.

## HDFS paths

- Input: `/webloganalytics/input/nasa`
- Output: `/webloganalytics/output/hourly-traffic`

## Run

From the project root:

```bash
chmod +x scripts/run_hourly_traffic_job.sh
./scripts/run_hourly_traffic_job.sh
```

The script reuses the NASA logs already present in HDFS, rebuilds the Maven project, runs all unit tests, launches the MapReduce job, checks the total represented requests, and prints the 20 busiest hours.

## Validation expectations

For the current NASA input used by the project:

- Input records: 3,461,613
- Valid records expected from the shared parser: 3,461,580
- Malformed records expected from the shared parser: 33
- Sum of hourly request counts should equal the valid-record total (3,461,580).

The number of distinct hour buckets depends on the timestamps represented in the input and should be taken from the actual job output, not hard-coded.
