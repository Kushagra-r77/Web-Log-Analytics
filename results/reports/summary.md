# Analytics summary

Generated from the Hadoop MapReduce output of the NASA HTTP logs (July + August 1995). Aggregate figures only.

## Overall traffic

- Total valid requests: **3,461,580**
- 2xx (successful): 3,100,521 (89.57%)
- 3xx (redirect / not modified): 339,843 (9.82%)
- 4xx (client errors): 21,110 (0.61%)
- 5xx (server errors): 106 (0.00%)

### HTTP status codes

| Code | Meaning | Requests | % |
|---|---|---|---|
| 200 | OK | 3,100,521 | 89.570 |
| 302 | Found (temporary redirect) | 73,070 | 2.111 |
| 304 | Not Modified | 266,773 | 7.707 |
| 400 | Bad Request | 15 | 0.000 |
| 403 | Forbidden | 224 | 0.006 |
| 404 | Not Found | 20,871 | 0.603 |
| 500 | Internal Server Error | 65 | 0.002 |
| 501 | Not Implemented | 41 | 0.001 |

### HTTP methods

| Method | Requests | % |
|---|---|---|
| GET | 3,453,426 | 99.764 |
| HEAD | 7,917 | 0.229 |
| POST | 222 | 0.006 |
| UNKNOWN | 15 | 0.000 |

## Traffic over time

- Hourly buckets: 1,369 across 58 days (1995-07-01 to 1995-08-31)
- Hours are in the server's local time (UTC-04:00, as recorded in the log).
- Calendar days with no requests in the data: 1995-07-29, 1995-07-30, 1995-07-31, 1995-08-02
- Busiest hours of the day (all days combined): 15:00 (230,665), 12:00 (227,228), 13:00 (225,347)

### Ten busiest hours

| Hour (UTC-04:00) | Requests |
|---|---|
| 1995-07-13T09:00-04:00 | 14,926 |
| 1995-07-13T08:00-04:00 | 11,567 |
| 1995-07-13T10:00-04:00 | 10,214 |
| 1995-07-13T11:00-04:00 | 9,748 |
| 1995-07-13T12:00-04:00 | 8,533 |
| 1995-07-05T14:00-04:00 | 8,034 |
| 1995-07-13T14:00-04:00 | 7,478 |
| 1995-07-13T13:00-04:00 | 7,327 |
| 1995-07-13T15:00-04:00 | 7,298 |
| 1995-07-05T16:00-04:00 | 7,211 |

### Five busiest days

| Date | Requests |
|---|---|
| 1995-07-13 | 134,202 |
| 1995-07-06 | 100,960 |
| 1995-07-05 | 94,575 |
| 1995-07-12 | 92,535 |
| 1995-08-31 | 90,125 |

## Broken links (HTTP 404)

- Distinct missing paths: 3,296
- 404 responses counted: 20,871

### Top 10 missing paths

| Path | Count |
|---|---|
| /pub/winvn/readme.txt | 2,004 |
| /pub/winvn/release.txt | 1,732 |
| /shuttle/missions/STS-69/mission-STS-69.html | 683 |
| /shuttle/missions/sts-68/ksc-upclose.gif | 428 |
| /history/apollo/a-001/a-001-patch-small.gif | 384 |
| /history/apollo/sa-1/sa-1-patch-small.gif | 383 |
| /://spacelink.msfc.nasa.gov | 381 |
| /images/crawlerway-logo.gif | 374 |
| /elv/DELTA/uncons.htm | 372 |
| /history/apollo/pad-abort-test-1/pad-abort-test-1-patch-small.gif | 359 |

## Bandwidth and popular resources

- Distinct resources: 8,971
- Requests represented: 3,461,580
- Total known bytes transferred: **65.52 GB** (65,524,307,881 bytes)
- Requests whose byte count was '-' (unknown, excluded from the total): 33,873

### Top 10 most requested resources

| Path | Requests | MB sent |
|---|---|---|
| /images/NASA-logosmall.gif | 208,798 | 131.8 |
| /images/KSC-logosmall.gif | 164,976 | 169.4 |
| /images/MOSAIC-logosmall.gif | 127,916 | 40.6 |
| /images/USA-logosmall.gif | 127,082 | 26.0 |
| /images/WORLD-logosmall.gif | 125,933 | 73.8 |
| /images/ksclogo-medium.gif | 121,580 | 629.8 |
| /ksc.html | 83,919 | 563.7 |
| /images/launch-logo.gif | 76,009 | 114.7 |
| /history/apollo/images/apollo-logo1.gif | 68,898 | 71.8 |
| /shuttle/countdown/ | 64,741 | 255.2 |

### Top 10 resources by bandwidth

| Path | Requests | GB sent |
|---|---|---|
| /shuttle/missions/sts-71/movies/sts-71-launch.mpg | 4,142 | 3.20 |
| /shuttle/missions/sts-71/movies/sts-71-mir-dock.mpg | 1,988 | 1.41 |
| /shuttle/missions/sts-71/movies/sts-71-tcdt-crew-walkout.mpg | 2,197 | 1.14 |
| /shuttle/missions/sts-70/movies/sts-70-launch.mpg | 1,988 | 1.10 |
| /shuttle/technology/sts-newsref/stsref-toc.html | 13,940 | 1.06 |
| /shuttle/missions/sts-53/movies/sts-53-launch.mpg | 1,148 | 1.03 |
| /shuttle/missions/sts-69/count69.gif | 24,383 | 1.01 |
| /shuttle/countdown/video/livevideo2.gif | 16,856 | 0.98 |
| /shuttle/countdown/count70.gif | 21,417 | 0.92 |
| /shuttle/countdown/count.gif | 22,237 | 0.83 |

### Bandwidth by file type (top 8)

| Type | Requests | GB sent | % of bytes |
|---|---|---|---|
| gif | 1,989,672 | 24.18 | 36.9 |
| mpg | 44,720 | 19.46 | 29.7 |
| html | 751,737 | 11.18 | 17.1 |
| jpg | 79,765 | 6.72 | 10.3 |
| txt | 51,555 | 1.18 | 1.8 |
| (directory) | 232,328 | 1.04 | 1.6 |
| wav | 6,783 | 0.74 | 1.1 |
| jpeg | 12,178 | 0.50 | 0.8 |

