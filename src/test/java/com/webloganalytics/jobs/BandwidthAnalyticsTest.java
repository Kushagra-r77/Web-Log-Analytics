package com.webloganalytics.jobs;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.util.Optional;
import org.junit.jupiter.api.Test;

class BandwidthAnalyticsTest {
    @Test
    void stripsQueryStringsAndFragments() {
        assertEquals(Optional.of("/images/logo.gif"),
                BandwidthAnalytics.normalizeResource("/images/logo.gif?size=large#top"));
    }

    @Test
    void absoluteUrlIsReducedToPathWithoutAuthority() {
        assertEquals(Optional.of("/docs/index.html"),
                BandwidthAnalytics.normalizeResource("http://example.test/docs/index.html?q=1"));
    }

    @Test
    void rootAbsoluteUrlUsesRootPath() {
        assertEquals(Optional.of("/"),
                BandwidthAnalytics.normalizeResource("http://example.test"));
    }

    @Test
    void schemeLessDoubleSlashPathKeepsItsFirstDirectory() {
        // Real NASA log typo: "//history/..." is a path, not a host name.
        assertEquals(Optional.of("//history/apollo/apollo-13.html"),
                BandwidthAnalytics.normalizeResource("//history/apollo/apollo-13.html"));
    }

    @Test
    void absentTargetsAreReportedAsMissing() {
        assertTrue(BandwidthAnalytics.normalizeResource("-").isEmpty());
        assertTrue(BandwidthAnalytics.normalizeResource("*").isEmpty());
        assertTrue(BandwidthAnalytics.normalizeResource(" ").isEmpty());
        assertTrue(BandwidthAnalytics.normalizeResource(null).isEmpty());
    }

    @Test
    void preservesPathCaseAndPercentEncoding() {
        assertEquals(Optional.of("/Images/My%20Logo.GIF"),
                BandwidthAnalytics.normalizeResource("/Images/My%20Logo.GIF"));
        assertFalse(BandwidthAnalytics.normalizeResource("/Images/My%20Logo.GIF")
                .orElseThrow().contains("example.test"));
    }

    @Test
    void writableRoundTripsAllCounters() throws Exception {
        BandwidthAnalytics.ResourceTrafficStats original =
                new BandwidthAnalytics.ResourceTrafficStats(7L, 12345L, 2L);
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        try (DataOutputStream out = new DataOutputStream(bytes)) {
            original.write(out);
        }

        BandwidthAnalytics.ResourceTrafficStats copy =
                new BandwidthAnalytics.ResourceTrafficStats();
        try (DataInputStream in = new DataInputStream(new ByteArrayInputStream(bytes.toByteArray()))) {
            copy.readFields(in);
        }

        assertEquals(7L, copy.requestCount());
        assertEquals(12345L, copy.knownBytes());
        assertEquals(2L, copy.unknownByteCount());
    }
}
