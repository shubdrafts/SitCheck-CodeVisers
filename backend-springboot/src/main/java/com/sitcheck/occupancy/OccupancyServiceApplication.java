package com.sitcheck.occupancy;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.boot.context.properties.ConfigurationPropertiesScan;

/**
 * Entry point for the SitCheck occupancy microservice.
 *
 * <p>This service is a Java/Spring Boot replacement for the old
 * {@code backend/server.js} Node/Express app. It does one job: relay live
 * table-occupancy numbers (produced by the YOLO detection script) to and
 * from the {@code table_occupancy} table in the existing Supabase project,
 * over Supabase's REST (PostgREST) API - exactly like the Node service did,
 * but with request validation, structured errors, and test coverage.
 *
 * <p>Nothing else about SitCheck changes: auth, restaurants, bookings, and
 * reviews still talk to Supabase directly from the Flutter app.
 */
@SpringBootApplication
@ConfigurationPropertiesScan
public class OccupancyServiceApplication {

    public static void main(String[] args) {
        SpringApplication.run(OccupancyServiceApplication.class, args);
    }
}
