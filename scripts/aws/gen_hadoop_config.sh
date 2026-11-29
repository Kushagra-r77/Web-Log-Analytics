#!/usr/bin/env bash
# Write a single-node (pseudo-distributed) Hadoop configuration sized for this machine.
#   gen_hadoop_config.sh <conf_dir> <data_dir>
# Memory settings are derived from the RAM the machine reports, so the same script
# works on a 4 GB or an 8 GB instance.
set -euo pipefail
CONF="${1:?conf dir}"
DATA="${2:?data dir}"

TOTAL_MB="$(free -m | awk '/^Mem:/ {print $2}')"
CORES="$(nproc)"
# Leave ~1.8 GB for the OS and the four Hadoop daemons (NameNode, DataNode, ResourceManager, NodeManager).
NM_MB=$(( TOTAL_MB - 1800 ))
(( NM_MB < 1024 )) && NM_MB=1024
(( NM_MB > 6144 )) && NM_MB=6144
NM_MB=$(( NM_MB / 256 * 256 ))
TASK_MB=512
TASK_HEAP=$(( TASK_MB * 8 / 10 ))
if (( TOTAL_MB < 3500 )); then
  echo "WARNING: only ${TOTAL_MB} MB RAM. Hadoop may be unstable; use an instance with >= 4 GB." >&2
fi

mkdir -p "$CONF" "$DATA/dfs/name" "$DATA/dfs/data" "$DATA/tmp"

cat > "$CONF/core-site.xml" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<configuration>
  <property><name>fs.defaultFS</name><value>hdfs://localhost:9000</value></property>
  <property><name>hadoop.tmp.dir</name><value>$DATA/tmp</value></property>
</configuration>
XML

cat > "$CONF/hdfs-site.xml" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<configuration>
  <property><name>dfs.replication</name><value>1</value></property>
  <property><name>dfs.namenode.name.dir</name><value>file://$DATA/dfs/name</value></property>
  <property><name>dfs.datanode.data.dir</name><value>file://$DATA/dfs/data</value></property>
</configuration>
XML

cat > "$CONF/mapred-site.xml" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<configuration>
  <property><name>mapreduce.framework.name</name><value>yarn</value></property>
  <property><name>mapreduce.application.classpath</name>
    <value>\$HADOOP_MAPRED_HOME/share/hadoop/mapreduce/*:\$HADOOP_MAPRED_HOME/share/hadoop/mapreduce/lib/*</value></property>
  <property><name>yarn.app.mapreduce.am.env</name><value>HADOOP_MAPRED_HOME=\${HADOOP_HOME}</value></property>
  <property><name>mapreduce.map.env</name><value>HADOOP_MAPRED_HOME=\${HADOOP_HOME}</value></property>
  <property><name>mapreduce.reduce.env</name><value>HADOOP_MAPRED_HOME=\${HADOOP_HOME}</value></property>
  <property><name>yarn.app.mapreduce.am.resource.mb</name><value>$TASK_MB</value></property>
  <property><name>yarn.app.mapreduce.am.command-opts</name><value>-Xmx${TASK_HEAP}m</value></property>
  <property><name>mapreduce.map.memory.mb</name><value>$TASK_MB</value></property>
  <property><name>mapreduce.map.java.opts</name><value>-Xmx${TASK_HEAP}m</value></property>
  <property><name>mapreduce.reduce.memory.mb</name><value>$TASK_MB</value></property>
  <property><name>mapreduce.reduce.java.opts</name><value>-Xmx${TASK_HEAP}m</value></property>
</configuration>
XML

cat > "$CONF/yarn-site.xml" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<configuration>
  <property><name>yarn.resourcemanager.hostname</name><value>localhost</value></property>
  <property><name>yarn.nodemanager.aux-services</name><value>mapreduce_shuffle</value></property>
  <property><name>yarn.nodemanager.env-whitelist</name>
    <value>JAVA_HOME,HADOOP_COMMON_HOME,HADOOP_HDFS_HOME,HADOOP_CONF_DIR,CLASSPATH_PREPEND_DISTCACHE,HADOOP_YARN_HOME,HADOOP_HOME,PATH,LANG,TZ,HADOOP_MAPRED_HOME</value></property>
  <property><name>yarn.nodemanager.resource.memory-mb</name><value>$NM_MB</value></property>
  <property><name>yarn.nodemanager.resource.cpu-vcores</name><value>$CORES</value></property>
  <property><name>yarn.scheduler.minimum-allocation-mb</name><value>256</value></property>
  <property><name>yarn.scheduler.maximum-allocation-mb</name><value>$NM_MB</value></property>
  <property><name>yarn.nodemanager.vmem-check-enabled</name><value>false</value></property>
  <property><name>yarn.nodemanager.disk-health-checker.max-disk-utilization-per-disk-percentage</name><value>98</value></property>
</configuration>
XML

echo "localhost" > "$CONF/workers"
echo "Wrote Hadoop config to $CONF  (RAM ${TOTAL_MB} MB -> YARN ${NM_MB} MB, ${CORES} vcores, tasks ${TASK_MB} MB)"
