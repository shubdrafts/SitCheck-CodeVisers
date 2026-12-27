package com.sitcheck.occupancy.controller;

import com.sitcheck.occupancy.dto.ApiResponse;
import com.sitcheck.occupancy.dto.DirectionsResponse;
import com.sitcheck.occupancy.service.DirectionsService;
import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import org.springframework.validation.annotation.Validated;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

/**
 * GET /api/directions?originLat=..&originLng=..&destLat=..&destLng=..[&mode=DRIVE]
 *
 * <p>Returns one route between the two points so the Flutter map can draw it
 * in-app. Same {@link ApiResponse} envelope as the occupancy endpoints, so the
 * client parses both the same way.
 */
@Validated
@RestController
@RequestMapping("/api/directions")
public class DirectionsController {

    private final DirectionsService directionsService;

    public DirectionsController(DirectionsService directionsService) {
        this.directionsService = directionsService;
    }

    @GetMapping
    public ApiResponse<DirectionsResponse> route(
            @RequestParam @Min(-90) @Max(90) double originLat,
            @RequestParam @Min(-180) @Max(180) double originLng,
            @RequestParam @Min(-90) @Max(90) double destLat,
            @RequestParam @Min(-180) @Max(180) double destLng,
            @RequestParam(required = false, defaultValue = "DRIVE") String mode) {

        return ApiResponse.ok(
                directionsService.route(originLat, originLng, destLat, destLng, mode));
    }
}
