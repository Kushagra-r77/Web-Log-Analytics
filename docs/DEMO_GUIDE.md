# Demo guide and viva preparation

## 12-minute demo flow

| Min | Show | Say |
|---|---|---|
| 0-1 | `docs/architecture.png` | Problem: analyse 3.46 M web-server log lines. Pipeline: raw logs in S3 -> EC2 running Hadoop -> HDFS -> MapReduce -> results back to S3. |
| 1-3 | AWS console: two S3 buckets, EC2 instance, IAM role, security group | Buckets are private and encrypted. The instance has an IAM role instead of access keys. Only SSH from my IP is open. |
| 3-4 | SSH session: `jps`, `hdfs dfsadmin -report` | NameNode keeps metadata, DataNode stores blocks, ResourceManager/NodeManager run the jobs. It is single-node (pseudo-distributed): real daemons, one machine. |
| 4-5 | `hdfs dfs -ls -R /webloganalytics/input` | The two logs (373 MB) are split into 128 MB blocks: 4 blocks, so 4 map tasks. |
| 5-8 | `./scripts/run_all_jobs.sh` (or one job live, the rest pre-run) | Mapper parses a line and emits (key, 1). Shuffle/sort groups by key. Reducer sums. Combiner pre-sums on the map side to cut shuffle traffic. |
| 8-9 | `results/reports/summary.md` and `status_codes.csv` | 89.6 % 200, 7.7 % 304, 0.6 % 404. Busiest hour 13 July 09:00. 65.5 GB transferred; videos dominate bandwidth. |
| 9-10 | `verification_report.txt` | Every table was recomputed in plain Python and matches key by key. |
| 10-11 | `performance_scaling.svg` | Run time vs input size. Scale 1 is real; larger sizes are replicas of the same data. |
| 11-12 | S3 processed bucket; `99_cleanup.sh` explained | Results are stored back in S3; all resources are deleted afterwards to avoid cost. |

Keep a fallback: the local WSL2 run and screenshots of the AWS run. If AWS is slow, show the screenshots and the local run.

## Say / don't say

* **Say:** "single-node Hadoop with real HDFS and YARN daemons", "synthetic replicas for the scaling test",
  "33 malformed lines are counted and excluded", "the NASA dataset page asks not to analyse hosts, so none of our jobs read them".
* **Don't say:** "distributed across multiple machines", "big data of several gigabytes" (the real data is 373 MB),
  or that anything ran on AWS that did not.

## Likely questions

**What is HDFS?** A distributed file system. Files are split into blocks (128 MB default) that are replicated across
DataNodes; the NameNode holds the directory tree and block locations. Here replication is 1 because there is one DataNode.

**NameNode vs DataNode?** NameNode: metadata only (which blocks make up which file, where they are). DataNode: stores the actual blocks and reports to the NameNode.

**What does YARN do?** It allocates CPU/memory containers and runs the MapReduce tasks: the ResourceManager schedules, the NodeManager launches containers on the machine.

**Walk me through a job.** Input splits -> one map task per split -> mapper emits (key, value) per line -> combiner pre-aggregates locally -> shuffle sends all values of a key to one reducer, sorted by key -> reducer aggregates -> output written to HDFS as `part-r-00000`.

**Why a combiner?** The mapper emits 3.46 M records; the combiner reduces them to a few thousand before the network shuffle (in the hourly-traffic job, 3,461,580 map outputs became 1,371 records before the shuffle).

**Why only one reducer?** The outputs are small (8 to 8,971 keys); one reducer yields a single sorted file. For huge key spaces you would use several.

**How many map tasks and why?** Four: two files of 196 MB and 161 MB, each split into two 128 MB blocks.

**Which part is "distributed"?** The programming model and architecture (split data, parallel map, shuffle, reduce) and the cloud storage/compute pieces. The cluster itself is one node; adding nodes needs no code change.

**How do you know the results are right?** Unit tests, matching counters across jobs, and an independent Python recomputation that matches key by key (`docs/VERIFICATION.md`).

**What are malformed records?** 33 lines with stray quotes inside the URL; counted by a Hadoop counter and excluded.

**What does `-` in the bytes field mean?** Unknown size (33,873 requests). We treat it as unknown, not zero, and exclude it from bandwidth totals.

**Why do 304 responses transfer 0 bytes?** 304 means "Not Modified": the browser's cached copy is still valid.

**Why S3 + EC2 instead of EMR?** EMR is a paid managed service; installing Hadoop ourselves shows what is under the hood and keeps cost near zero.

**How is access controlled?** The EC2 instance uses an IAM role allowing only the two buckets. No keys in code or in git. Buckets block public access. SSH is open only to my IP.

**What would change at real big-data scale?** More nodes (HDFS replication 3, several DataNodes), more reducers, data in S3 read directly (S3A) or EMR, compression/columnar formats, or Spark.

**What does the scaling test show?** Describe what YOUR chart shows (run time vs input size on one node; parallelism is limited by the number of CPU cores, so tasks queue when there are more map tasks than cores). Larger inputs are replicas of the same files, so they show scaling behaviour, not new information.

**Privacy?** Hosts/IPs are never stored or emitted; only aggregate traffic.

**What would you improve?** Multi-node cluster, a job for top URLs by hour, MapReduce counters exported to a dashboard, automated deployment with infrastructure-as-code.
