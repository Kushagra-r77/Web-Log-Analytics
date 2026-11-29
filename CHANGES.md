# What changed in this package (compared with WebLogAnalytics_1.zip)

## Java (one change)
* `BandwidthAnalytics.normalizeResource`: host stripping now requires `uri.isAbsolute() && uri.getHost() != null`,
  the same rule as `NotFoundResourceAnalytics`. Before, a scheme-less `//history/apollo/x.html` typo lost its first
  directory and merged with another URL. New unit test: `schemeLessDoubleSlashPathKeepsItsFirstDirectory`.
  (30 tests in total, was 29.) See `docs/VERIFICATION.md`, finding 1.

## New scripts
* `scripts/run_all_jobs.sh` - build once, load HDFS, run all five jobs, timing table.
* `scripts/collect_results.sh` + `scripts/make_reports.py` - export outputs, build CSV reports and `summary.md`.
* `scripts/verify_with_python.py` (+ `reference/expected_hadoop_summary.json`) - independent verification.
* `scripts/run_scaling_benchmark.sh` + `scripts/plot_performance.py` - performance evaluation (synthetic replicas labelled).
* `scripts/archive_local_config.sh` - saves the Hadoop config that really ran locally.
* `scripts/common.sh` - shared helpers. Your existing `run_*_job.sh` scripts are unchanged.
* `scripts/aws/` - `01_create_buckets.sh`, `02_launch_ec2.sh`, `ec2_setup.sh`, `ec2_start_hadoop.sh`,
  `ec2_stop_hadoop.sh`, `ec2_run_pipeline.sh`, `99_cleanup.sh`, `gen_hadoop_config.sh`, IAM policy templates, `aws.env.example`.

## New documentation
`README.md`, `docs/architecture.(svg|png)`, `docs/AWS_DEPLOYMENT.md`, `docs/DEMO_GUIDE.md`, `docs/VERIFICATION.md`,
`data/README.md`, `results/README.md`, `config/hadoop/README.md`; `.gitignore` extended (data, keys, AWS settings).

## Not included on purpose
`target/` (rebuild it), `data/raw/` (the 373 MB logs stay on your laptop; `data/README.md` explains how to re-download).
Extract this zip over your existing project folder, or into a new folder and copy `data/raw` back.

## Your next steps (in order)
1. Extract over your project folder. In WSL: `cd` to it, `chmod +x scripts/*.sh scripts/*.py scripts/aws/*.sh`.
2. Start Hadoop (`sudo service ssh start; start-dfs.sh; start-yarn.sh`) and run `./scripts/run_all_jobs.sh`.
   It runs `mvn clean package` first: **all 30 tests must pass** (this compiles the one Java change).
3. `./scripts/collect_results.sh`, then `python3 scripts/verify_with_python.py --hadoop-dir results/hdfs_output | tee results/verification_report.txt` - expect all PASS.
4. `./scripts/run_scaling_benchmark.sh` and `./scripts/archive_local_config.sh`.
5. Create the GitHub repository and push (check `git status` shows no `data/` or keys).
6. Follow `docs/AWS_DEPLOYMENT.md`.
Send me any error output and I will fix it.
