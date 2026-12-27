package com.sitcheck.occupancy.dto;

import java.time.Instant;

/** Matches the old Node backend's {@code GET /health} response shape. */
public class HealthResponse {

    private final String status;
    private final String timestamp;

    public HealthResponse(String status) {
        this.status = status;
        this.timestamp = Instant.now().toString();
    }

    public String getStatus() {
        return status;
    }

    public String getTimestamp() {
        return timestamp;
    }
}
