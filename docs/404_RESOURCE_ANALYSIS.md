# HTTP 404 Resource Analytics

## Purpose

This MapReduce job counts HTTP 404 (Not Found) responses by requested resource path. It is intended to identify the resources that most frequently produced missing-page responses in the NASA HTTP access logs.

## Processing

1. Each input line is parsed with the shared `ApacheLogParser`.
2. Valid records with status code `404` are selected.
3. The requested resource is normalized for aggregation:
   - query strings (`?key=value`) and fragments (`#section`) are removed;
   - an absolute request URI is reduced to its raw path;
   - path case and percent-encoding are preserved;
   - missing targets and `*` are skipped.
4. The mapper emits `(resource path, 1)`. A combiner and reducer sum counts for each path.
5. The HDFS output is grouped by resource path. The run script sorts a local copy by descending count and displays the top 20.

## Privacy

The parser does not expose client host/IP fields. This job emits only aggregate resource paths and their request counts; it does not profile individual visitors. Query strings are removed before output so query parameter values are not included in the resource key.

## Run

From the project root:

```bash
chmod +x scripts/run_404_resource_job.sh
./scripts/run_404_resource_job.sh
```

The script builds the Maven project, reuses NASA log files already present in `/webloganalytics/input/nasa` (uploads missing files), removes only the prior `/webloganalytics/output/not-found-resources` directory, and runs the job.

## Validation

The job reports these counters:

- `VALID_RECORDS`
- `MALFORMED_RECORDS`
- `HTTP_404_RECORDS`
- `COUNTED_404_RESOURCES`
- `SKIPPED_404_WITHOUT_RESOURCE`

The sum of the resource counts should equal `COUNTED_404_RESOURCES`, which is `HTTP_404_RECORDS - SKIPPED_404_WITHOUT_RESOURCE`.

The preceding status-code job counted 20,871 HTTP 404 records on the current dataset. With the same inputs and parser, this job's `HTTP_404_RECORDS` counter should match that result. If no 404 records lack a usable resource target, the resource counts should also sum to 20,871.
