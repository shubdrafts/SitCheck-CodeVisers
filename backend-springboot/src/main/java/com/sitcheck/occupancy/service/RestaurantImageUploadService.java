package com.sitcheck.occupancy.service;

import com.sitcheck.occupancy.config.SupabaseProperties;
import com.sitcheck.occupancy.exception.DirectionsException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.stereotype.Service;
import org.springframework.web.client.RestClient;
import org.springframework.web.client.RestClientResponseException;

import java.util.List;
import java.util.Map;

/**
 * Uploads restaurant banner / menu images on the owner's behalf.
 *
 * <p>Why the server does this rather than the app calling Supabase Storage
 * directly: the storage RLS policy for the {@code restaurants} bucket has
 * proven fragile to get in place on a fresh project, and when it is missing
 * every upload fails with an opaque "new row violates row-level security
 * policy". The service role bypasses RLS, so uploads work regardless of the
 * policy state.
 *
 * <p>That bypass is exactly why ownership is verified here instead: the
 * caller's Supabase JWT is checked against Supabase's own auth endpoint, and
 * the upload is refused unless that user actually owns the restaurant. The
 * app never sees the service role key.
 */
@Service
public class RestaurantImageUploadService {

    private static final Logger log = LoggerFactory.getLogger(RestaurantImageUploadService.class);

    /** Refuse anything larger; the app already downscales to 1920x1080/85%. */
    private static final int MAX_BYTES = 8 * 1024 * 1024;

    private static final String BUCKET = "restaurants";

    private final RestClient supabaseRestClient;
    private final SupabaseProperties properties;

    public RestaurantImageUploadService(RestClient supabaseRestClient,
                                        SupabaseProperties properties) {
        this.supabaseRestClient = supabaseRestClient;
        this.properties = properties;
    }

    /**
     * @param kind "banner" or "menu" - only used in the stored filename
     * @return the public URL of the stored image
     */
    public String upload(String userJwt, String restaurantId, String kind, byte[] image) {
        if (image == null || image.length == 0) {
            throw new DirectionsException("Empty image upload", HttpStatus.BAD_REQUEST);
        }
        if (image.length > MAX_BYTES) {
            throw new DirectionsException(
                    "Image is larger than " + (MAX_BYTES / (1024 * 1024)) + " MB",
                    HttpStatus.PAYLOAD_TOO_LARGE);
        }

        String userId = resolveUserId(userJwt);
        requireOwnership(userId, restaurantId);

        String safeKind = "menu".equalsIgnoreCase(kind) ? "menu" : "banner";
        String objectName = "restaurants/%s/%s_%d.jpg"
                .formatted(restaurantId, safeKind, System.currentTimeMillis());

        try {
            RestClient.create()
                    .post()
                    .uri(properties.getUrl() + "/storage/v1/object/" + BUCKET + "/" + objectName)
                    .header("apikey", properties.getKey())
                    .header("Authorization", "Bearer " + properties.getKey())
                    .contentType(MediaType.IMAGE_JPEG)
                    .body(image)
                    .retrieve()
                    .toBodilessEntity();
        } catch (RestClientResponseException e) {
            log.warn("Storage upload failed ({}): {}",
                    e.getStatusCode().value(), e.getResponseBodyAsString());
            throw new DirectionsException("Could not store the image", e,
                    HttpStatus.valueOf(e.getStatusCode().value()));
        }

        String publicUrl = properties.getUrl()
                + "/storage/v1/object/public/" + BUCKET + "/" + objectName;
        log.info("Stored {} image for restaurant {} ({} bytes)", safeKind, restaurantId, image.length);
        return publicUrl;
    }

    /** Asks Supabase who this token belongs to. An invalid token yields 401. */
    private String resolveUserId(String userJwt) {
        if (userJwt == null || userJwt.isBlank()) {
            throw new DirectionsException("Sign in to upload images", HttpStatus.UNAUTHORIZED);
        }
        try {
            Map<String, Object> user = RestClient.create()
                    .get()
                    .uri(properties.getUrl() + "/auth/v1/user")
                    .header("apikey", properties.getKey())
                    .header("Authorization", "Bearer " + userJwt)
                    .retrieve()
                    .body(Map.class);

            Object id = user == null ? null : user.get("id");
            if (id == null) {
                throw new DirectionsException("Could not identify the signed-in user",
                        HttpStatus.UNAUTHORIZED);
            }
            return id.toString();
        } catch (RestClientResponseException e) {
            throw new DirectionsException("Your session has expired - sign in again", e,
                    HttpStatus.UNAUTHORIZED);
        }
    }

    /** The whole point of the JWT check: only the owner may write these images. */
    private void requireOwnership(String userId, String restaurantId) {
        List<Map<String, Object>> rows = supabaseRestClient.get()
                .uri("/restaurants?select=id&id=eq." + restaurantId + "&owner_id=eq." + userId)
                .retrieve()
                .body(new org.springframework.core.ParameterizedTypeReference<>() {
                });

        if (rows == null || rows.isEmpty()) {
            throw new DirectionsException(
                    "You can only upload images for your own restaurant", HttpStatus.FORBIDDEN);
        }
    }
}
