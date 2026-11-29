# NASA HTTP log format and parser decisions

The observed records use this layout:

```text
host ident auth [timestamp] "HTTP request" status bytes
```

Example (host value shown only to explain the input format):

```text
199.72.81.55 - - [01/Jul/1995:00:00:01 -0400] "GET /history/apollo/ HTTP/1.0" 200 6245
```

The parser extracts the timestamp (including its UTC offset), HTTP method,
requested resource, status code, and byte count. It deliberately does not
store or return the host field. This project focuses on aggregate traffic
patterns, not individual hosts or visitors.

A byte field of `-` is treated as unknown rather than as a measured zero.
Malformed lines and invalid timestamps/status codes are rejected by returning
an empty parse result. MapReduce jobs will count these cases with Hadoop
counters rather than silently treating them as valid requests.

The hour bucket is formatted using the timestamp's original offset, so the
NASA log's `-0400` local clock is retained for time-of-day traffic analysis.
