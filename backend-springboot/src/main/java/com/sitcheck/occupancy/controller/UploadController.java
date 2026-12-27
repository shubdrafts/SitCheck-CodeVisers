package com.sitcheck.occupancy.controller;

import com.sitcheck.occupancy.dto.ApiResponse;
import com.sitcheck.occupancy.service.RestaurantImageUploadService;
import org.springframework.http.MediaType;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.util.Map;

/**
 * POST /api/uploads/restaurant-image?restaurantId=..&kind=banner|menu
 *
 * <p>Raw JPEG bytes in the body, the owner's Supabase JWT in the
 * Authorization header. Returns {@code {"success":true,"data":{"url":...}}}.
 *
 * <p>Exists because direct browser/app uploads to Supabase Storage depend on
 * an RLS policy that is easy to end up without, and its failure mode is an
 * opaque 403. Going through the server makes the upload work regardless,
 * while still refusing anyone who does not own the restaurant.
 */
@RestController
@RequestMapping("/api/uploads")
public class UploadController {

    private final RestaurantImageUploadService uploadService;

    public UploadController(RestaurantImageUploadService uploadService) {
        this.uploadService = uploadService;
    }

    @PostMapping(value = "/restaurant-image", consumes = MediaType.ALL_VALUE)
    public ApiResponse<Map<String, String>> uploadRestaurantImage(
            @RequestHeader(value = "Authorization", required = false) String authorization,
            @RequestParam String restaurantId,
            @RequestParam(defaultValue = "banner") String kind,
            @RequestBody byte[] image) {

        String jwt = authorization == null ? null
                : authorization.replaceFirst("(?i)^Bearer\\s+", "").trim();

        String url = uploadService.upload(jwt, restaurantId, kind, image);
        return ApiResponse.ok(Map.of("url", url));
    }
}
