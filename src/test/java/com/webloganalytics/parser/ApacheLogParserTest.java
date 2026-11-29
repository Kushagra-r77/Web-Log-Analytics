package com.webloganalytics.parser;

import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.*;

class ApacheLogParserTest {
    @Test
    void parsesTypicalSuccessfulRequest() {
        var result = ApacheLogParser.parse(
                "199.72.81.55 - - [01/Jul/1995:00:00:01 -0400] " +
                "\"GET /history/apollo/ HTTP/1.0\" 200 6245");

        assertTrue(result.isPresent());
        var entry = result.orElseThrow();
        assertEquals("GET", entry.method());
        assertEquals("/history/apollo/", entry.resource());
        assertEquals(200, entry.statusCode());
        assertEquals(6245L, entry.bytesTransferred());
        assertTrue(entry.bytesKnown());
        assertEquals("01/Jul/1995:00", entry.hourBucket());
    }

    @Test
    void parsesNotModifiedResponseWithZeroBytes() {
        var entry = ApacheLogParser.parse(
                "host.example - - [01/Jul/1995:00:00:11 -0400] " +
                "\"GET /shuttle/countdown/liftoff.html HTTP/1.0\" 304 0")
                .orElseThrow();

        assertEquals(304, entry.statusCode());
        assertEquals(0L, entry.bytesTransferred());
        assertTrue(entry.bytesKnown());
        assertFalse(entry.isNotFound());
    }

    @Test
    void acceptsUnknownByteCount() {
        var entry = ApacheLogParser.parse(
                "host.example - - [01/Jul/1995:00:00:11 -0400] " +
                "\"GET /missing HTTP/1.0\" 404 -")
                .orElseThrow();

        assertEquals(404, entry.statusCode());
        assertTrue(entry.isNotFound());
        assertFalse(entry.bytesKnown());
        assertEquals(0L, entry.bytesTransferred());
    }

    @Test
    void rejectsMalformedLines() {
        assertTrue(ApacheLogParser.parse("not a valid access log line").isEmpty());
        assertTrue(ApacheLogParser.parse("").isEmpty());
        assertTrue(ApacheLogParser.parse(null).isEmpty());
    }

    @Test
    void rejectsInvalidTimestamp() {
        var line = "host.example - - [not-a-date] " +
                "\"GET / HTTP/1.0\" 200 10";
        assertTrue(ApacheLogParser.parse(line).isEmpty());
    }

    @Test
    void rejectsOutOfRangeStatusCode() {
        var line = "host.example - - [01/Jul/1995:00:00:11 -0400] " +
                "\"GET / HTTP/1.0\" 999 10";
        assertTrue(ApacheLogParser.parse(line).isEmpty());
    }

    @Test
    void doesNotExposeHostValueInParsedRecord() {
        var entry = ApacheLogParser.parse(
                "sensitive-host.example - - [01/Jul/1995:00:00:01 -0400] " +
                "\"GET /index.html HTTP/1.0\" 200 20")
                .orElseThrow();

        assertEquals("GET", entry.method());
        assertEquals("/index.html", entry.resource());
        assertFalse(entry.toString().contains("sensitive-host.example"));
    }
}
