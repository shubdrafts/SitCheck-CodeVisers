package com.sitcheck.occupancy.controller;

import com.sitcheck.occupancy.dto.HealthResponse;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * Kept at the same {@code /health} path (in addition to Spring Boot
 * Actuator's richer {@code /actuator/health}) purely for drop-in
 * compatibility with anything already polling the old Node backend's
 * health check.
 */
@RestController
public class HealthController {

    @GetMapping("/health")
    public HealthResponse health() {
        return new HealthResponse("ok");
    }
}
