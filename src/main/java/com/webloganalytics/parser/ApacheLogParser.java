package com.webloganalytics.parser;

import java.time.OffsetDateTime;
import java.time.format.DateTimeFormatter;
import java.time.format.DateTimeParseException;
import java.util.Locale;
import java.util.Optional;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Parser for the NASA HTTP access logs, which use the common/Apache log layout:
 * host ident auth [timestamp] "request" status bytes
 *
 * Host values are deliberately not retained or exposed. The project analyses
 * aggregate traffic patterns, not individual hosts or visitors.
 */
public final class ApacheLogParser {
    private static final Pattern LOG_PATTERN = Pattern.compile(
            "^(\\S+)\\s+\\S+\\s+\\S+\\s+\\[([^\\]]+)]\\s+\"([^\"]*)\"\\s+(\\d{3})\\s+(\\S+)\\s*$"
    );

    private static final DateTimeFormatter TIMESTAMP_FORMATTER =
            DateTimeFormatter.ofPattern("dd/MMM/yyyy:HH:mm:ss Z", Locale.US);

    private static final DateTimeFormatter HOUR_FORMATTER =
            DateTimeFormatter.ofPattern("dd/MMM/yyyy:HH", Locale.US);

    private ApacheLogParser() {
        // Utility class.
    }

    /**
     * Parses one access-log line. Malformed records return Optional.empty().
     * A byte field of "-" is accepted as an unknown byte count.
     */
    public static Optional<ParsedLogEntry> parse(String line) {
        if (line == null || line.isBlank()) {
            return Optional.empty();
        }

        Matcher matcher = LOG_PATTERN.matcher(line);
        if (!matcher.matches()) {
            return Optional.empty();
        }

        try {
            OffsetDateTime timestamp = OffsetDateTime.parse(
                    matcher.group(2), TIMESTAMP_FORMATTER);

            String request = matcher.group(3).trim();
            String method = "UNKNOWN";
            String resource = "-";

            if (!request.isEmpty() && !request.equals("-")) {
                String[] requestParts = request.split("\\s+", 3);
                if (requestParts.length >= 2) {
                    method = requestParts[0].toUpperCase(Locale.ROOT);
                    resource = requestParts[1];
                }
            }

            int statusCode = Integer.parseInt(matcher.group(4));
            if (statusCode < 100 || statusCode > 599) {
                return Optional.empty();
            }

            String byteField = matcher.group(5);
            boolean bytesKnown = !byteField.equals("-");
            long bytesTransferred = bytesKnown ? Long.parseLong(byteField) : 0L;
            if (bytesTransferred < 0) {
                return Optional.empty();
            }

            return Optional.of(new ParsedLogEntry(
                    timestamp, method, resource, statusCode,
                    bytesTransferred, bytesKnown));
        } catch (DateTimeParseException | NumberFormatException ex) {
            return Optional.empty();
        }
    }

    /** A parsed record without any host/IP information. */
    public record ParsedLogEntry(
            OffsetDateTime timestamp,
            String method,
            String resource,
            int statusCode,
            long bytesTransferred,
            boolean bytesKnown) {

        /** Returns an hour bucket in the timestamp's original UTC offset. */
        public String hourBucket() {
            return HOUR_FORMATTER.format(timestamp);
        }

        public boolean isNotFound() {
            return statusCode == 404;
        }

        public boolean isServerError() {
            return statusCode >= 500 && statusCode <= 599;
        }
    }
}
