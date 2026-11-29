package com.webloganalytics.jobs;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.webloganalytics.parser.ApacheLogParser;
import com.webloganalytics.parser.ApacheLogParser.ParsedLogEntry;
import java.util.Optional;
import org.junit.jupiter.api.Test;

class HourlyTrafficAnalyticsTest {
    private ParsedLogEntry parse(String line) {
        Optional<ParsedLogEntry> parsed = ApacheLogParser.parse(line);
        assertTrue(parsed.isPresent(), "Test access-log line should parse");
        return parsed.orElseThrow();
    }

    @Test
    void formatsHourAsSortableYearMonthDayAndPreservesOffset() {
        ParsedLogEntry entry = parse(
                "192.0.2.10 - - [01/Jul/1995:00:15:01 -0400] \"GET / HTTP/1.0\" 200 10");
        assertEquals("1995-07-01T00:00-04:00",
                HourlyTrafficAnalytics.formatHourBucket(entry));
    }

    @Test
    void requestsWithinSameHourShareSameBucket() {
        ParsedLogEntry first = parse(
                "192.0.2.10 - - [01/Jul/1995:00:01:01 -0400] \"GET /a HTTP/1.0\" 200 10");
        ParsedLogEntry second = parse(
                "192.0.2.11 - - [01/Jul/1995:00:59:59 -0400] \"GET /b HTTP/1.0\" 404 20");
        assertEquals(HourlyTrafficAnalytics.formatHourBucket(first),
                HourlyTrafficAnalytics.formatHourBucket(second));
    }

    @Test
    void requestsInDifferentHoursHaveDifferentBuckets() {
        ParsedLogEntry first = parse(
                "192.0.2.10 - - [01/Jul/1995:00:59:59 -0400] \"GET /a HTTP/1.0\" 200 10");
        ParsedLogEntry second = parse(
                "192.0.2.11 - - [01/Jul/1995:01:00:00 -0400] \"GET /b HTTP/1.0\" 200 20");
        assertEquals("1995-07-01T00:00-04:00",
                HourlyTrafficAnalytics.formatHourBucket(first));
        assertEquals("1995-07-01T01:00-04:00",
                HourlyTrafficAnalytics.formatHourBucket(second));
    }

    @Test
    void chronologicalKeysSortCorrectlyAcrossMonthBoundary() {
        ParsedLogEntry july = parse(
                "192.0.2.10 - - [31/Jul/1995:23:00:00 -0400] \"GET /a HTTP/1.0\" 200 10");
        ParsedLogEntry august = parse(
                "192.0.2.11 - - [01/Aug/1995:00:00:00 -0400] \"GET /b HTTP/1.0\" 200 20");
        String julyKey = HourlyTrafficAnalytics.formatHourBucket(july);
        String augustKey = HourlyTrafficAnalytics.formatHourBucket(august);
        assertTrue(julyKey.compareTo(augustKey) < 0);
    }

    @Test
    void differentOffsetsRemainExplicitInBuckets() {
        ParsedLogEntry minusFour = parse(
                "192.0.2.10 - - [01/Jul/1995:00:00:00 -0400] \"GET /a HTTP/1.0\" 200 10");
        ParsedLogEntry utc = parse(
                "192.0.2.11 - - [01/Jul/1995:00:00:00 +0000] \"GET /b HTTP/1.0\" 200 20");
        assertEquals("1995-07-01T00:00-04:00",
                HourlyTrafficAnalytics.formatHourBucket(minusFour));
        assertEquals("1995-07-01T00:00Z",
                HourlyTrafficAnalytics.formatHourBucket(utc));
    }
}
