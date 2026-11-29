# Verification: how we know the results are correct

Running a Hadoop job successfully only proves it did not crash. This project checks that the numbers are right.

## Layer 1 - unit tests (30 tests, `mvn test`)

JUnit tests cover the log parser (normal lines, `-` byte counts, bad timestamps, out-of-range status codes,
host never exposed) and the helper logic of each job (resource normalisation, method normalisation, hour
bucketing, Writable serialisation).

## Layer 2 - Hadoop counters agree across jobs

Every job reads the same input and reports the same figures:

| Counter | Value | Meaning |
|---|---|---|
| Map input records | 3,461,613 | lines in the two NASA files (equals `wc -l` + 1 final line without newline) |
| `VALID_RECORDS` | 3,461,580 | lines that parsed |
| `MALFORMED_RECORDS` | 33 | lines rejected (counted, not hidden) |

3,461,580 + 33 = 3,461,613. The status-code counts, the HTTP-method counts and the 1,369 hourly buckets all sum to
3,461,580.

## Layer 3 - independent Python recomputation

`scripts/verify_with_python.py` reads the raw logs and recomputes every table with a **different parsing
technique** (positional tokenising, not the Java regular expression), then compares:

1. against the numbers printed by the first Hadoop run (`reference/expected_hadoop_summary.json`), and
2. with `--hadoop-dir results/hdfs_output`, **key by key against the real Hadoop output files**.

```bash
python3 scripts/verify_with_python.py --hadoop-dir results/hdfs_output
```

Result on the full NASA data (prepared before the final run): **17 of 17 checks pass** against the first Hadoop
run - input/valid/malformed counts, all eight status codes, all four HTTP methods, 20,871 404 responses,
3,296 distinct 404 paths and their top-20, 1,369 hourly buckets and the top-20 busiest hours.
The Python output files are also **byte-for-byte the same size** as Hadoop's `Bytes Written` counters
(`status-codes` 72, `http-methods` 42, `hourly-traffic` 38,191, `not-found-resources` 105,311).

The script exits non-zero on any mismatch. It was tested against deliberately corrupted output files and reports
the exact differing keys.

### Independent reference numbers for the bandwidth job

The bandwidth job's output was not part of the first run, so these are the values the Python calculation (and the
project's own Java parser run outside Hadoop) agree on. Your Hadoop output must match them:

* 8,971 distinct resources
* 3,461,580 requests represented
* 65,524,307,881 known bytes (about 65.52 GB)
* 33,873 requests with an unknown byte count (`-`)
* heaviest resource: `/shuttle/missions/sts-71/movies/sts-71-launch.mpg` - 4,142 requests, 3,196,457,118 bytes

## What the 33 malformed lines are

Real defects in the 1995 logs, for example `"GET /images/" HTTP/1.0"` (a stray quote inside the URL) or
`"GET / " HTTP/1.0"`. A strict parser cannot tell where the request ends, so they are rejected on purpose.
Breakdown of the 33: 30 are 404 responses, 1 is a 403, 1 is a 200, and 1 is a truncated line containing only a host
name. They are 0.001 % of the data, so they do not change any conclusion.

## Findings made while preparing the final package

1. **Inconsistent URL rule (fixed).** The 404 job reduced a URL to its path only when it had a scheme *and* a valid
   host (`isAbsolute() && getHost() != null`); the bandwidth job did it whenever any authority was present. A typo such as
   `//history/apollo/x.html` is a path, not a host, but the bandwidth job would have turned it into `/apollo/x.html`
   and merged it with a different URL. `BandwidthAnalytics` now uses the same rule as the 404 job, and a unit test
   (`schemeLessDoubleSlashPathKeepsItsFirstDirectory`) pins it down. This was the only Java change; it affects a
   handful of records out of 3.46 million.
2. Both normalisation paths were re-run with the project's real `ApacheLogParser` and the exact `normalizeResource`
   code outside Hadoop and compared with Python: 3,296 / 3,296 distinct 404 paths and 8,971 / 8,971 bandwidth
   resources identical, zero differences.

## Limits of this verification

* The Java jobs could not be rebuilt in the environment that prepared this package (no Hadoop/Maven access), so the
  one Java edit is compiled and tested the first time you run `mvn clean package` (the script `run_all_jobs.sh` does it).
* Verification proves the jobs implement the stated rules on this dataset. It does not prove the rules are the only
  sensible ones (for example, how malformed lines or query strings are treated is a documented design choice).
