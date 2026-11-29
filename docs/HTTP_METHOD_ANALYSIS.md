# HTTP Method Analytics

## Purpose

This MapReduce job measures the distribution of HTTP request methods in the NASA HTTP access logs. It aggregates counts such as GET, POST, HEAD and any other method tokens present in the dataset.

## Processing

1. Each input line is parsed with the project's shared `ApacheLogParser`.
2. Malformed log records are counted and excluded.
3. Valid request methods are normalized to uppercase.
4. Missing or malformed method tokens are grouped as `UNKNOWN` rather than silently discarded.
5. The mapper emits `(method, 1)`, a combiner performs local summation, and the reducer writes the final count for each method.

Client host/IP values are never emitted or aggregated.

## Output

HDFS output directory:

`/webloganalytics/output/http-methods`

Each output row has the form:

`METHOD<TAB>REQUEST_COUNT`

The execution script prints the distribution sorted by request count.

## Validation

The script runs `mvn clean package` before submitting the job. On the full dataset, the following should reconcile with previous analytics jobs:

- Valid records: 3,461,580
- Malformed records: 33
- Sum of method counts: 3,461,580

The number and names of methods, including any `UNKNOWN` records, are determined by the actual dataset output.
