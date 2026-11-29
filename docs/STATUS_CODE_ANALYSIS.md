# HTTP status-code analytics job

This job uses the existing `ApacheLogParser` and Hadoop MapReduce to count records by HTTP response status code.

## Output

The reducer writes rows in this form:

```text
200    <request-count>
304    <request-count>
404    <request-count>
500    <request-count>
```

Only aggregate status-code counts are emitted. Host/IP values are not retained or analysed.

## Build and run

From the project root (where `pom.xml` is located):

```bash
mvn clean package
```

Upload the extracted NASA logs to HDFS:

```bash
hdfs dfs -mkdir -p /webloganalytics/input/nasa
hdfs dfs -put -f data/raw/extracted/*.log /webloganalytics/input/nasa/
```

Run the job (the output path must not already exist):

```bash
hadoop jar target/weblog-analytics-1.0.0.jar \
  com.webloganalytics.jobs.StatusCodeAnalytics \
  /webloganalytics/input/nasa \
  /webloganalytics/output/status-codes
```

Read the output:

```bash
hdfs dfs -cat /webloganalytics/output/status-codes/part-r-00000
```

The job counters include `VALID_RECORDS` and `MALFORMED_RECORDS`.

If rerunning, remove only the previous output directory first; do not format the NameNode:

```bash
hdfs dfs -rm -r /webloganalytics/output/status-codes
```
