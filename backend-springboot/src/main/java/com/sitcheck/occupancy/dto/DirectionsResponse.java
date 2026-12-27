package com.sitcheck.occupancy.dto;

import com.fasterxml.jackson.annotation.JsonProperty;

/**
 * A single driving route, flattened to what the map screen actually draws.
 *
 * @param encodedPolyline Google's encoded-polyline string. The Flutter side
 *                        decodes it into the points of a {@code Polyline}.
 * @param distanceMeters  total route distance
 * @param durationSeconds estimated travel time
 */
public record DirectionsResponse(
        String encodedPolyline,
        int distanceMeters,
        long durationSeconds
) {

    // Jackson serialises a record's COMPONENTS only. Without @JsonProperty
    // these two computed methods are silently absent from the JSON, and the
    // map banner renders blank where the distance and time should be.
    /** "4.2 km" / "850 m" - formatted here so every client agrees. */
    @JsonProperty("distanceLabel")
    public String distanceLabel() {
        if (distanceMeters >= 1000) {
            return String.format("%.1f km", distanceMeters / 1000.0);
        }
        return distanceMeters + " m";
    }

    /** "1 hr 5 min" / "12 min" / "1 min". */
    @JsonProperty("durationLabel")
    public String durationLabel() {
        long minutes = Math.max(1, Math.round(durationSeconds / 60.0));
        if (minutes < 60) {
            return minutes + " min";
        }
        long hours = minutes / 60;
        long remainder = minutes % 60;
        return remainder == 0 ? hours + " hr" : hours + " hr " + remainder + " min";
    }
}
