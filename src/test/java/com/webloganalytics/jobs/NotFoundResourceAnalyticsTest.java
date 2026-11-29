package com.webloganalytics.jobs;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.util.Optional;
import org.junit.jupiter.api.Test;

class NotFoundResourceAnalyticsTest {
    @Test
    void removesQueryStringToGroupSameResource() {
        assertEquals(Optional.of("/missing/page.html"),
                NotFoundResourceAnalytics.normalizeResource("/missing/page.html?source=home"));
    }

    @Test
    void removesFragmentFromResource() {
        assertEquals(Optional.of("/missing/page.html"),
                NotFoundResourceAnalytics.normalizeResource("/missing/page.html#section"));
    }

    @Test
    void extractsPathFromAbsoluteRequestUri() {
        assertEquals(Optional.of("/missing/page.html"),
                NotFoundResourceAnalytics.normalizeResource(
                        "http://example.test/missing/page.html?source=home"));
    }

    @Test
    void preservesCaseAndPercentEncoding() {
        assertEquals(Optional.of("/Missing/%7Epage"),
                NotFoundResourceAnalytics.normalizeResource("/Missing/%7Epage?x=1"));
    }

    @Test
    void rejectsMissingOrNonPathTargets() {
        assertTrue(NotFoundResourceAnalytics.normalizeResource(null).isEmpty());
        assertTrue(NotFoundResourceAnalytics.normalizeResource("-").isEmpty());
        assertTrue(NotFoundResourceAnalytics.normalizeResource("*").isEmpty());
        assertTrue(NotFoundResourceAnalytics.normalizeResource("?only=query").isEmpty());
    }
}
