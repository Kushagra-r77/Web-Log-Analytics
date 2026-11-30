# Control panel and dashboard

A small web page that runs the pipeline with buttons and shows every result on one page.
No extra packages: it uses Python 3 from the standard library and runs the same scripts as the command line.

## Local (laptop, WSL Ubuntu)
    cd ~/WebLogAnalytics        # your project folder
    bash scripts/start_ui.sh
Open http://localhost:8080. Buttons: 1 Start Hadoop, 2 Run the 5 jobs, 3 Collect results, 4 Verify, or "Run everything".

## On AWS EC2
On the server: `cd Web-Log-Analytics && git pull && bash scripts/start_ui.sh` (mode is detected automatically from ~/.hadoop_env).
On your laptop (WSL), in a second terminal:
    ssh -i ~/.ssh/weblog-key.pem -L 8080:localhost:8080 -L 9870:localhost:9870 -L 8088:localhost:8088 ubuntu@<EC2-PUBLIC-DNS>
Open http://localhost:8080. "Run everything" runs the whole S3 -> HDFS -> jobs -> reports -> S3 pipeline.

## Notes
- The server listens on 127.0.0.1 only and rejects requests without its own header, so other pages/machines cannot trigger runs.
- One task runs at a time; "Stop task" cancels it.
- Results come from results/reports, results/verification_report.txt and the performance CSVs; the page reloads them when a task ends.
- Every chart has a Table button; the Theme button switches light/dark.
