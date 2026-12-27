package com.sitcheck.occupancy.controller;

import com.sitcheck.occupancy.dto.ApiResponse;
import com.sitcheck.occupancy.dto.OccupancyDataResponse;
import com.sitcheck.occupancy.dto.OccupancyRow;
import com.sitcheck.occupancy.dto.OccupancyUpdateRequest;
import com.sitcheck.occupancy.service.OccupancyService;
import jakarta.validation.Valid;
import org.springframework.web.bind.annotation.*;

import java.util.List;

/**
 * API-compatible replacement for the old Node backend's occupancy routes.
 * Same paths, same query params, same JSON shapes - so the Flutter app
 * (DemoScreen / TableOccupancyScreen) needs no changes beyond pointing its
 * base URL at wherever this service is running.
 */
@RestController
@RequestMapping("/api/occupancy")
public class OccupancyController {

    private final OccupancyService occupancyService;

    public OccupancyController(OccupancyService occupancyService) {
        this.occupancyService = occupancyService;
    }

    /** GET /api/occupancy?restaurantId=... */
    @GetMapping
    public ApiResponse<OccupancyDataResponse> getLatest(
            @RequestParam(required = false) String restaurantId) {
        return ApiResponse.ok(occupancyService.getLatest(restaurantId));
    }

    /** GET /api/occupancy/history?limit=10 */
    @GetMapping("/history")
    public ApiResponse<List<OccupancyRow>> getHistory(
            @RequestParam(required = false, defaultValue = "10") int limit) {
        int safeLimit = Math.min(Math.max(limit, 1), 500); // clamp: the old backend let this be unbounded
        return ApiResponse.ok(occupancyService.getHistory(safeLimit));
    }

    /** POST /api/occupancy/update - called by the YOLO detection script. */
    @PostMapping("/update")
    public ApiResponse<OccupancyRow> update(@Valid @RequestBody OccupancyUpdateRequest request) {
        return ApiResponse.ok(occupancyService.recordUpdate(request));
    }

    /** POST /api/occupancy/reset?restaurantId=... - called by reset_demo.bat after a demo. */
    @PostMapping("/reset")
    public ApiResponse<java.util.Map<String, Integer>> reset(@RequestParam String restaurantId) {
        return ApiResponse.ok(java.util.Map.of("tablesRestored", occupancyService.endDemo(restaurantId)));
    }
}
