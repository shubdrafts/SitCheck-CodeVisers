package com.sitcheck.occupancy.dto;

/**
 * Shape of the "data" object inside {@code GET /api/occupancy} responses.
 * Kept byte-for-byte compatible with the old Node backend's response, which
 * the Flutter app (DemoScreen / TableOccupancyScreen) already parses:
 * occupied, vacant, total, timestamp, and a duplicated "lastUpdated" alias.
 */
public class OccupancyDataResponse {

    private final Integer occupied;
    private final Integer vacant;
    private final Integer total;
    private final String timestamp;
    private final String lastUpdated;

    private OccupancyDataResponse(Integer occupied, Integer vacant, Integer total, String timestamp) {
        this.occupied = occupied;
        this.vacant = vacant;
        this.total = total;
        this.timestamp = timestamp;
        this.lastUpdated = timestamp;
    }

    public static OccupancyDataResponse of(OccupancyRow row) {
        return new OccupancyDataResponse(row.getOccupied(), row.getVacant(), row.getTotal(), row.getTimestamp());
    }

    /** Used when Supabase has no rows yet for this restaurant - matches the old Node "zeros" fallback. */
    public static OccupancyDataResponse empty() {
        return new OccupancyDataResponse(0, 0, 0, null);
    }

    public Integer getOccupied() {
        return occupied;
    }

    public Integer getVacant() {
        return vacant;
    }

    public Integer getTotal() {
        return total;
    }

    public String getTimestamp() {
        return timestamp;
    }

    public String getLastUpdated() {
        return lastUpdated;
    }
}
