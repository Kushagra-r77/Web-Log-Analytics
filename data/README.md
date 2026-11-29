# Data (not stored in git)

The project uses the public **NASA Kennedy Space Center WWW server logs** from the
[Internet Traffic Archive](https://ita.ee.lbl.gov/html/contrib/NASA-HTTP.html)
(July 1 - July 31, 1995 and August 1 - August 31, 1995).

The dataset page asks users not to analyse individual hosts; this project aggregates by status, hour,
method and URL only.

## Download and extract

```bash
mkdir -p data/raw/archives data/raw/extracted
cd data/raw/archives
wget -c ftp://ita.ee.lbl.gov/traces/NASA_access_log_Jul95.gz      # 20,676,672 bytes
wget -c ftp://ita.ee.lbl.gov/traces/NASA_access_log_Aug95.gz      # 16,633,316 bytes
gzip -t NASA_access_log_Jul95.gz NASA_access_log_Aug95.gz          # integrity check
cd ../../..
gzip -dc data/raw/archives/NASA_access_log_Jul95.gz > data/raw/extracted/access_log_Jul95.log
gzip -dc data/raw/archives/NASA_access_log_Aug95.gz > data/raw/extracted/access_log_Aug95.log
wc -l data/raw/extracted/*.log          # expect 1,891,714 + 1,569,898 = 3,461,612 newlines (3,461,613 records)
```

(The ITA site is plain FTP; some browsers cannot open it. `wget` works.)

Expected record count seen by Hadoop: **3,461,613** input records, of which 3,461,580 parse and 33 are malformed.
