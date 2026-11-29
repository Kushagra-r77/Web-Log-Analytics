# Distributed Web Log Analytics Engine using AWS and Hadoop MapReduce

Course project (UCS531 Cloud Computing). Five custom **Java MapReduce** jobs analyse the public
**NASA Kennedy Space Center HTTP access logs** (July + August 1995, 3.46 million requests, 373 MB)
on a **single-node Hadoop 3.5.0** cluster (HDFS + YARN), locally on WSL2 Ubuntu and on **AWS**
(S3 + EC2 + IAM). Every result is cross-checked by an independent Python calculation.

![Architecture](docs/architecture.png)

## What it computes

| Job (Java class) | Question it answers | HDFS output folder |
|---|---|---|
| `StatusCodeAnalytics` | How many requests per HTTP status code? | `status-codes` |
| `HourlyTrafficAnalytics` | How much traffic in each hour? (peak periods) | `hourly-traffic` |
| `NotFoundResourceAnalytics` | Which missing pages (404) are requested most? | `not-found-resources` |
| `HttpMethodAnalytics` | GET / HEAD / POST split | `http-methods` |
| `BandwidthAnalytics` | Requests and bytes per URL (top URLs, heaviest URLs) | `bandwidth-by-resource` |

Headline results (full tables in `results/reports/summary.md` after you run the pipeline):

* 3,461,580 valid requests; 33 malformed lines are counted and reported, never silently dropped.
* 89.6 % returned 200, 7.7 % 304 (not modified), 0.6 % 404.
* Busiest hour: 13 July 1995, 09:00-10:00 (14,926 requests).
* About 65.5 GB of known bytes transferred; the three biggest items are Shuttle STS-71 launch/docking videos.

## Privacy

The NASA dataset page asks users not to analyse individual hosts. The parser **never stores or emits the host/IP
field**, and no job groups by visitor. Only aggregate traffic per status, hour, method and URL is produced.

## Repository layout

```
src/main/java/com/webloganalytics/   parser/ + jobs/ (Mapper, Combiner, Reducer per job)
src/test/java/...                    JUnit tests (30 tests)
scripts/                             run_*.sh, run_all_jobs.sh, collect_results.sh, verify_with_python.py,
                                     make_reports.py, run_scaling_benchmark.sh, plot_performance.py
scripts/aws/                         S3 + IAM + EC2 launch, Hadoop setup, pipeline, cleanup
config/hadoop/                       Hadoop configuration (see config/hadoop/README.md)
reference/                           numbers printed by the first Hadoop run (baseline for verification)
docs/                                one design note per job, architecture, AWS guide, demo guide, verification
data/README.md                       how to download the NASA logs (data is NOT in git)
results/                             generated outputs (see results/README.md)
```

## Run it locally (WSL2 Ubuntu 24.04, Java 17, Maven, Hadoop 3.5.0)

```bash
# one-time: get the data (see data/README.md), then every session:
sudo service ssh start
start-dfs.sh && start-yarn.sh && jps          # NameNode, DataNode, SecondaryNameNode, ResourceManager, NodeManager

./scripts/run_all_jobs.sh                     # build + test, load HDFS, run all 5 jobs, timing table
./scripts/collect_results.sh                  # export outputs, build CSV reports + summary.md
python3 scripts/verify_with_python.py --hadoop-dir results/hdfs_output    # independent check, ~1.5 min
./scripts/run_scaling_benchmark.sh            # run time vs input size (1x, 2x, 4x) + chart
./scripts/archive_local_config.sh             # save the Hadoop config that actually ran

stop-yarn.sh && stop-dfs.sh
```

Each job also has its own script (`scripts/run_status_code_job.sh`, ... ) if you want to run one at a time.

## Run it on AWS

See [`docs/AWS_DEPLOYMENT.md`](docs/AWS_DEPLOYMENT.md) (personal Free-plan account or the AWS Academy sandbox).
In short: S3 raw bucket -> EC2 (IAM role, SSH from one IP) -> HDFS -> MapReduce -> reports -> S3 processed bucket.

## Verification

Three independent layers (details in [`docs/VERIFICATION.md`](docs/VERIFICATION.md)):

1. JUnit tests for the parser and every job's helper logic.
2. Counters: valid + malformed = input lines; every job reports the same 3,461,580 / 33.
3. A separate Python implementation (different parsing technique) recomputes every table from the raw logs
   and must match Hadoop key by key.

## Honest scope and limitations

* **Single-node (pseudo-distributed) Hadoop**: real HDFS + YARN + MapReduce daemons, but one machine and
  replication factor 1. It demonstrates the programming model and the pipeline, not multi-node fault tolerance.
* The real dataset is 373 MB. Larger inputs in the benchmark are **synthetic replicas** of the same files and
  are labelled as such.
* 33 of 3,461,613 lines (0.001 %) are malformed (stray quote characters inside the URL) and are excluded.
* 33,873 requests have an unknown byte count (`-`); they are excluded from bandwidth totals.
* Times are the server's local time (UTC-04:00) as recorded in the log.
