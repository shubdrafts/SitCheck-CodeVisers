package com.sitcheck.occupancy.service;

import com.sitcheck.occupancy.dto.OccupancyDataResponse;
import com.sitcheck.occupancy.dto.OccupancyRow;
import com.sitcheck.occupancy.dto.OccupancyUpdateRequest;

import java.util.List;

public interface OccupancyService {

    /**
     * Latest occupancy snapshot, optionally scoped to one restaurant.
     * Returns an "all zeros" response (never throws) when there is no data yet.
     */
    OccupancyDataResponse getLatest(String restaurantId);

    /** Most recent {@code limit} rows, newest first. */
    List<OccupancyRow> getHistory(int limit);

    /** Validates and persists a new occupancy reading from the detection script. */
    OccupancyRow recordUpdate(OccupancyUpdateRequest request);

    /**
     * Puts the tables back to how they were just before the demo video
     * started. Returns how many were put back (0 when no demo has run).
     */
    int endDemo(String restaurantId);
}
