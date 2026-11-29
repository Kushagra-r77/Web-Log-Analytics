# Bandwidth Analytics by Resource

## Goal

Aggregate request counts and transferred bytes by requested resource path using a Hadoop MapReduce job.
The job does not retain, emit, or analyse client host/IP values.

## Input and parsing

The job reuses the NASA access logs already stored in HDFS at `/webloganalytics/input/nasa`.
It uses the project's `ApacheLogParser`. A byte value of `-` is treated as unknown, not as a measured zero-byte transfer.
Query strings and fragments are removed from request targets so variants of the same path are grouped. For absolute request URLs (a scheme plus a valid host, e.g. `http://host/path`), only the path is retained; a scheme-less `//dir/file` typo is treated as a path and kept as written. This is the same rule the 404 job uses. Missing request targets are placed in an `[unknown-resource]` group so valid records remain represented in aggregate request counts.

## MapReduce design

- Mapper: parse each line, classify known/unknown byte counts, normalize the resource path, and emit one resource key with request count, known bytes, and unknown-byte count.
- Combiner: sum those three fields locally before shuffle.
- Reducer: sum values for each resource and write one aggregate row per resource.

Output columns are tab-separated:

`resource_path    request_count    known_transferred_bytes    unknown_byte_count`

## Validation

Expected reconciliation against earlier jobs:

- Valid records: `3,461,580`.
- Malformed records: `33`.
- Sum of resource request counts should equal all valid records (including any `[unknown-resource]` group).
- Known-byte records plus unknown-byte records should equal all valid records.
- Sum of per-resource unknown-byte counts should match `UNKNOWN_BYTE_RECORDS`.

The total-byte figure is the sum of known byte fields only; it excludes unknown values and must not be interpreted as a complete byte total if any unknown-byte records exist.

## Output location

`/webloganalytics/output/bandwidth-by-resource/part-r-00000`
