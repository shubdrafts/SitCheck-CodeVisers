package com.sitcheck.occupancy.service;

import com.sitcheck.occupancy.config.GoogleMapsProperties;
import com.sitcheck.occupancy.dto.DirectionsResponse;
import com.sitcheck.occupancy.exception.DirectionsException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.web.client.ResourceAccessException;
import org.springframework.web.client.RestClient;
import org.springframework.web.client.RestClientResponseException;

import java.util.List;
import java.util.Map;

/**
 * Proxies Google's Routes API so the Flutter app can draw a real route on its
 * own map instead of handing the user off to the Google Maps app.
 *
 * <p>Why the server does this rather than the app calling Google directly:
 * <ul>
 *   <li><b>CORS.</b> Google does not return CORS headers on the Routes REST
 *       endpoint, so a direct call from Flutter web is blocked by the browser.
 *       Proxying makes the same feature work on Chrome and Android alike.</li>
 *   <li><b>Key restriction.</b> Web-service APIs cannot be locked to an Android
 *       package + SHA-1, so a key shipped in the APK for this purpose would be
 *       usable by anyone who extracted it.</li>
 * </ul>
 */
@Service
public class DirectionsService {

    private static final Logger log = LoggerFactory.getLogger(DirectionsService.class);
    private static final String ENDPOINT = "https://routes.googleapis.com/directions/v2:computeRoutes";

    /**
     * Routes API bills per requested field, so ask only for what gets drawn.
     * Omitting this header is an error, not a default.
     */
    private static final String FIELD_MASK =
            "routes.duration,routes.distanceMeters,routes.polyline.encodedPolyline";

    private final RestClient restClient;
    private final GoogleMapsProperties properties;

    public DirectionsService(RestClient googleRoutesRestClient, GoogleMapsProperties properties) {
        this.restClient = googleRoutesRestClient;
        this.properties = properties;
    }

    /**
     * Tries Google first when a key is configured, and falls back to OSRM.
     *
     * <p>Google's Routes API needs billing enabled on the Cloud project, and
     * that is exactly the thing that can be unavailable when you need it.
     * OSRM is a public, keyless router that returns the same
     * precision-5 encoded polyline format, so the client decodes either
     * without knowing which one answered.
     */
    public DirectionsResponse route(double originLat, double originLng,
                                    double destLat, double destLng,
                                    String travelMode) {
        if (properties.isConfigured()) {
            try {
                return routeViaGoogle(originLat, originLng, destLat, destLng, travelMode);
            } catch (DirectionsException e) {
                log.warn("Google Routes failed ({}), falling back to OSRM: {}",
                        e.getStatus(), e.getMessage());
            }
        }
        return routeViaOsrm(originLat, originLng, destLat, destLng);
    }

    /**
     * Keyless fallback. The public OSRM demo server is fair-use only - fine
     * for a demo, but a self-hosted instance is the answer for real traffic.
     */
    private DirectionsResponse routeViaOsrm(double originLat, double originLng,
                                            double destLat, double destLng) {
        String uri = String.format(java.util.Locale.ROOT,
                "https://router.project-osrm.org/route/v1/driving/"
                        + "%f,%f;%f,%f?overview=full&geometries=polyline",
                originLng, originLat, destLng, destLat);   // OSRM takes lng,lat

        try {
            @SuppressWarnings("unchecked")
            Map<String, Object> response = RestClient.create()
                    .get().uri(uri).retrieve().body(Map.class);

            if (response == null || !"Ok".equals(response.get("code"))) {
                throw new DirectionsException("No route found between those two points.",
                        null, HttpStatus.NOT_FOUND);
            }
            if (!(response.get("routes") instanceof List<?> routes) || routes.isEmpty()
                    || !(routes.get(0) instanceof Map<?, ?> route)) {
                throw new DirectionsException("Routing service returned no usable route.",
                        null, HttpStatus.BAD_GATEWAY);
            }

            Object geometry = route.get("geometry");
            if (geometry == null || geometry.toString().isBlank()) {
                throw new DirectionsException("Route had no polyline.", null,
                        HttpStatus.BAD_GATEWAY);
            }

            int distance = route.get("distance") instanceof Number n ? (int) Math.round(n.doubleValue()) : 0;
            long seconds = route.get("duration") instanceof Number n2 ? Math.round(n2.doubleValue()) : 0;

            log.info("Routed via OSRM: {} m / {} s", distance, seconds);
            return new DirectionsResponse(geometry.toString(), distance, seconds);

        } catch (RestClientResponseException e) {
            throw new DirectionsException("Routing service rejected the request", e,
                    HttpStatus.valueOf(e.getStatusCode().value()));
        } catch (ResourceAccessException e) {
            throw new DirectionsException("Could not reach the routing service", e,
                    HttpStatus.SERVICE_UNAVAILABLE);
        }
    }

    private DirectionsResponse routeViaGoogle(double originLat, double originLng,
                                              double destLat, double destLng,
                                              String travelMode) {

        Map<String, Object> body = Map.of(
                "origin", waypoint(originLat, originLng),
                "destination", waypoint(destLat, destLng),
                "travelMode", normaliseMode(travelMode),
                // TRAFFIC_UNAWARE keeps the response fast and cheap; this is a
                // "how do I get there" line on a map, not turn-by-turn nav.
                "routingPreference", "TRAFFIC_UNAWARE",
                "polylineQuality", "OVERVIEW"
        );

        try {
            @SuppressWarnings("unchecked")
            Map<String, Object> response = restClient.post()
                    .uri(ENDPOINT)
                    .header("X-Goog-Api-Key", properties.getApiKey())
                    .header("X-Goog-FieldMask", FIELD_MASK)
                    .body(body)
                    .retrieve()
                    .body(Map.class);

            return parse(response);

        } catch (RestClientResponseException e) {
            // Google puts the useful part in the body; the status alone is
            // rarely enough to tell "key not enabled" from "bad coordinates".
            log.warn("Routes API rejected the request ({}): {}",
                    e.getStatusCode().value(), truncate(e.getResponseBodyAsString()));
            throw new DirectionsException(
                    "Could not fetch directions. Check that the Routes API is enabled "
                            + "for this key in Google Cloud Console.",
                    e, HttpStatus.valueOf(e.getStatusCode().value()));
        } catch (ResourceAccessException e) {
            throw new DirectionsException("Could not reach the Routes API", e,
                    HttpStatus.SERVICE_UNAVAILABLE);
        }
    }

    private DirectionsResponse parse(Map<String, Object> response) {
        if (response == null) {
            throw new DirectionsException("Routes API returned an empty response", null,
                    HttpStatus.BAD_GATEWAY);
        }

        Object routesValue = response.get("routes");
        if (!(routesValue instanceof List<?> routes) || routes.isEmpty()) {
            // A 200 with no routes means the two points aren't drivable-connected
            // (different landmass, or a point in the sea).
            throw new DirectionsException("No route exists between those two points.", null,
                    HttpStatus.NOT_FOUND);
        }

        if (!(routes.get(0) instanceof Map<?, ?> route)) {
            throw new DirectionsException("Unexpected Routes API payload", null,
                    HttpStatus.BAD_GATEWAY);
        }

        String encoded = null;
        if (route.get("polyline") instanceof Map<?, ?> polyline) {
            Object value = polyline.get("encodedPolyline");
            encoded = value == null ? null : value.toString();
        }
        if (encoded == null || encoded.isBlank()) {
            throw new DirectionsException("Routes API returned a route with no polyline", null,
                    HttpStatus.BAD_GATEWAY);
        }

        int distance = route.get("distanceMeters") instanceof Number n ? n.intValue() : 0;

        // duration arrives as a protobuf Duration string: "1234s".
        long seconds = 0;
        if (route.get("duration") instanceof String duration) {
            try {
                seconds = Long.parseLong(duration.replace("s", "").trim());
            } catch (NumberFormatException ignored) {
                log.debug("Could not parse duration '{}'", duration);
            }
        }

        return new DirectionsResponse(encoded, distance, seconds);
    }

    private static Map<String, Object> waypoint(double lat, double lng) {
        return Map.of("location", Map.of("latLng", Map.of("latitude", lat, "longitude", lng)));
    }

    /** Maps the client's mode onto the Routes API enum, defaulting to DRIVE. */
    private static String normaliseMode(String mode) {
        if (mode == null) {
            return "DRIVE";
        }
        return switch (mode.trim().toUpperCase()) {
            case "WALK", "WALKING" -> "WALK";
            case "BICYCLE", "BICYCLING" -> "BICYCLE";
            case "TWO_WHEELER", "TWOWHEELER" -> "TWO_WHEELER";
            case "TRANSIT" -> "TRANSIT";
            default -> "DRIVE";
        };
    }

    private static String truncate(String value) {
        if (value == null) {
            return "";
        }
        return value.length() <= 300 ? value : value.substring(0, 300) + "...";
    }
}
