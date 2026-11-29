package com.webloganalytics.jobs;

import static org.junit.jupiter.api.Assertions.assertEquals;

import org.junit.jupiter.api.Test;

class HttpMethodAnalyticsTest {
    @Test
    void preservesStandardUppercaseMethods() {
        assertEquals("GET", HttpMethodAnalytics.normalizeMethod("GET"));
        assertEquals("POST", HttpMethodAnalytics.normalizeMethod("POST"));
        assertEquals("HEAD", HttpMethodAnalytics.normalizeMethod("HEAD"));
    }

    @Test
    void convertsLowercaseMethodToUppercase() {
        assertEquals("GET", HttpMethodAnalytics.normalizeMethod("get"));
    }

    @Test
    void trimsSurroundingWhitespace() {
        assertEquals("POST", HttpMethodAnalytics.normalizeMethod("  post  "));
    }

    @Test
    void preservesExtensionMethodsContainingHyphens() {
        assertEquals("M-SEARCH", HttpMethodAnalytics.normalizeMethod("m-search"));
    }

    @Test
    void mapsMissingValuesToUnknown() {
        assertEquals("UNKNOWN", HttpMethodAnalytics.normalizeMethod(null));
        assertEquals("UNKNOWN", HttpMethodAnalytics.normalizeMethod(""));
        assertEquals("UNKNOWN", HttpMethodAnalytics.normalizeMethod("   "));
    }

    @Test
    void mapsValuesWithWhitespaceInsideTokenToUnknown() {
        assertEquals("UNKNOWN", HttpMethodAnalytics.normalizeMethod("GE T"));
    }
}
