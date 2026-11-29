# AWS deployment guide

Goal: run the same project on AWS - **S3 raw bucket -> EC2 (Hadoop) -> S3 processed bucket** - without spending
personal money. Two tracks:

* **Track A - personal AWS Free-plan account** (recommended: IAM roles allowed, no session timer).
* **Track B - AWS Academy sandbox** (no card needed; limits and a session timer).

> The scripts in `scripts/aws/` were written carefully and syntax-checked but could not be run against real AWS
> while preparing this package. Do the **rehearsal** (Part 3) before the evaluation and read each script's output.

## Cost and safety rules (Track A)

* Sign up for the **Free plan**, never the Paid plan. New accounts get $100 in credits (up to $100 more for
  activities such as launching an EC2 instance and creating a budget). The Free plan **closes the account instead
  of charging you** when credits run out or after 6 months; you can't extend it.
* You are only eligible if you have **never had an AWS account**. A university AWS Academy login is separate.
* Never click **Upgrade to Paid plan**. Never join an AWS Organization (it upgrades the account to Paid).
* Use only the ONE small instance the script launches. Terminate it when done (Part 5). A stopped instance still
  pays for its disk; terminating removes both.
* Estimated cost of the whole project: well under $5 of credit (a few hours of a 4 GB instance, a 30 GB disk for a few
  days, under 1 GB in S3). Verify under Billing -> Credits after each session.
* Turn on MFA for the root user, and do your work in CloudShell/EC2 with no access keys anywhere.

## Part 1 - Sign up and prepare (today)

1. Create the account with a **personal e-mail never used for AWS**, choose the **Free plan**, verify the card/phone.
   Sign-in: Billing console -> check "Free plan" and the credits balance.
2. Pick a region near you (for India: `ap-south-1`, Mumbai). Use the same region everywhere.
3. Billing -> Budgets -> create a $5 budget alert (also earns activity credits).
4. EC2 console -> Key pairs -> **Create key pair** (name `weblog-key`, type RSA, format `.pem`). Keep the downloaded file.
5. Push the repository to GitHub (public is simplest; it contains no data, keys or passwords):
   ```bash
   git init && git add . && git status        # check: no data/, no .pem, no aws.env
   git commit -m "Web log analytics: Hadoop MapReduce on NASA logs"
   git branch -M main && git remote add origin https://github.com/<you>/WebLogAnalytics.git && git push -u origin main
   ```
   If the repository must stay private, upload a zip of the project to the raw S3 bucket instead and
   `aws s3 cp` + `unzip` it on EC2.

## Part 2 - Build the cloud resources (CloudShell)

Open **AWS CloudShell** (the `>_` icon in the console toolbar, same region).

```bash
git clone https://github.com/<you>/WebLogAnalytics.git && cd WebLogAnalytics
cp scripts/aws/aws.env.example scripts/aws/aws.env
nano scripts/aws/aws.env          # set REGION, KEY_NAME, MY_IP_CIDR (your IP from https://checkip.amazonaws.com + /32)
bash scripts/aws/01_create_buckets.sh
```

Upload the two NASA `.gz` files (from `data/raw/archives/` on your laptop) to the raw bucket under the folder
`nasa/` using the S3 console (Create folder `nasa` -> Upload). Then:

```bash
bash scripts/aws/02_launch_ec2.sh
```

The script (a) creates an IAM role limited to the two buckets, (b) creates a security group allowing SSH from your IP
only, (c) launches one Ubuntu 24.04 instance of a free-plan-eligible type with at least 4 GB RAM, with a 30 GB disk
and IMDSv2 required, and (d) prints the SSH command. If it says no eligible type is available, set `INSTANCE_TYPE`
in `aws.env` to one listed on the EC2 launch page marked *Free tier eligible* (4 GB or more).

If CloudShell is unavailable, do the same by hand in the console: two private buckets (Block all public access ON),
an IAM role for EC2 using `scripts/aws/policies/` as the inline policy, one security group (SSH from My IP only),
and the instance.

## Part 3 - Run the pipeline on EC2 (this is the rehearsal; do it again on demo day)

From your laptop (WSL Ubuntu terminal; copy the key into the Linux file system first, Windows folders ignore `chmod`):

```bash
mkdir -p ~/.ssh && cp /mnt/c/Users/<you>/Downloads/weblog-key.pem ~/.ssh/ && chmod 400 ~/.ssh/weblog-key.pem
ssh -i ~/.ssh/weblog-key.pem ubuntu@<public DNS printed by the script>
```

On the instance:

```bash
git clone https://github.com/<you>/WebLogAnalytics.git && cd WebLogAnalytics
bash scripts/aws/ec2_setup.sh            # ~10 min: Java 17, Maven, AWS CLI, Hadoop 3.5.0 (checksum-verified)
source ~/.bashrc
export RAW_BUCKET=<raw bucket>  PROCESSED_BUCKET=<processed bucket>
bash scripts/aws/ec2_run_pipeline.sh     # ~15 min: S3 -> HDFS -> 5 jobs -> reports -> verification -> S3
# optional extras: BENCH=1 (scaling test), VERIFY=0 (skip Python check), SKIP_TESTS=1
```

The pipeline ends by printing the uploaded files in `s3://<processed bucket>/run-<time>/`.

To show the Hadoop web pages in your own browser during the demo (they are not public), open a second terminal:

```bash
ssh -i ~/.ssh/weblog-key.pem -L 9870:localhost:9870 -L 8088:localhost:8088 ubuntu@<public DNS>
# then browse http://localhost:9870  (NameNode / HDFS)  and  http://localhost:8088  (YARN jobs)
```

Useful commands: `jps` (daemons), `hdfs dfs -ls -R /webloganalytics`, `bash scripts/aws/ec2_stop_hadoop.sh`,
`bash scripts/aws/ec2_start_hadoop.sh`.

## Part 4 - Evidence to capture (screenshots, saved on your laptop)

S3 buckets with the raw files and the `run-...` results folder - EC2 instance details (type, region, IAM role) - IAM role
policy - security group rules (only port 22 from your IP) - `jps` showing NameNode, DataNode, ResourceManager,
NodeManager - `hdfs dfs -ls` of the input and output - the timing table and one job's output - `verification_report.txt`
(all PASS) - Billing -> Credits balance.
Also download the results: S3 console -> processed bucket -> download, or `aws s3 sync` from CloudShell. **Everything in
AWS is deleted in Part 5, so copy what you need first.**

## Part 5 - Clean up (after the evaluation)

In CloudShell: `bash scripts/aws/99_cleanup.sh` (lists everything, asks you to type DELETE). It terminates the instance,
deletes the security group, the IAM role it created and both buckets. Then confirm in the console that EC2 Instances,
Volumes, Elastic IPs and S3 are empty, and check Billing -> Credits.
If you want the account to stay unused, no further action is needed; the Free plan closes itself after 6 months.

## Timeline for a Tuesday-morning evaluation

| When | Do |
|---|---|
| Saturday/Sunday | Part 1, Part 2, Part 3 once, capture screenshots, copy results to the laptop. |
| Monday | Re-run `ec2_run_pipeline.sh` (or just the demo commands), practise the walkthrough in `docs/DEMO_GUIDE.md`. Leave the instance **stopped or running**, your choice; it costs cents. |
| Tuesday | Start the instance (or redeploy with the scripts), run, show. Keep local run + screenshots as fallback. |

## Track B - AWS Academy sandbox differences

* Region must be `us-east-1`. EC2 up to `t3.medium` (4 GB, enough for the generated Hadoop settings). EBS up to 35 GB.
* You cannot create IAM roles. In `aws.env` set `IAM_INSTANCE_PROFILE=LabInstanceProfile` and `KEY_NAME=vockey`
  (download the PEM from the lab's *Details* panel). The script then skips role creation.
* Everything is deleted when the session ends and the budget display updates only every few hours, so keep the
  session timer in view and download results before it ends.
* Start the lab only when you are ready to run the whole pipeline.

## Troubleshooting

| Symptom | Likely cause / fix |
|---|---|
| `01_create_buckets.sh` says bucket name taken | Set `RAW_BUCKET` / `PROCESSED_BUCKET` in `aws.env` to your own unique names. |
| `02_launch_ec2.sh`: key pair not found | Create it in the same region and use the same name as `KEY_NAME`. |
| `02_launch_ec2.sh`: instance type not eligible | Pick another type marked *Free tier eligible* with >= 4 GB. |
| SSH times out | Your public IP changed; edit the security group's SSH rule to your current IP. |
| `Permission denied (publickey)` | Use user `ubuntu`, and the `.pem` copied into `~/.ssh` with `chmod 400`. |
| Hadoop download fails | Mirrors rotate; `ec2_setup.sh` tries three. Re-run it; it resumes. |
| Job stuck in ACCEPTED | NodeManager not registered or too little RAM: `yarn node -list`, `free -m`; use >= 4 GB. |
| `aws s3 ...` AccessDenied on EC2 | The role isn't attached or the bucket names don't match the role policy. |
| Account suddenly restricted | Check Billing for the Free plan status and credits. |
