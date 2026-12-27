package com.sitcheck.occupancy.dto;

import com.fasterxml.jackson.annotation.JsonProperty;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;

/**
 * Body of {@code POST /api/occupancy/update} - sent by the YOLO detection
 * script whenever it counts occupied/vacant tables in the latest video
 * frame. Field names match what the old Node backend (and the Python
 * script) already send, so no caller changes are needed.
 *
 * <p>Unlike the old Node handler - which accepted this payload but never
 * validated it and never actually persisted it anywhere - every field here
 * is validated, and a valid request is written straight to Supabase.
 */
public class OccupancyUpdateRequest {

    @NotNull(message = "occupied is required")
    @Min(value = 0, message = "occupied cannot be negative")
    private Integer occupied;

    @NotNull(message = "vacant is required")
    @Min(value = 0, message = "vacant cannot be negative")
    private Integer vacant;

    @NotNull(message = "total is required")
    @Min(value = 0, message = "total cannot be negative")
    private Integer total;

    @NotBlank(message = "restaurant_id is required")
    @JsonProperty("restaurant_id")
    private String restaurantId;

    /**
     * Sent by the demo video only: while it plays, tables show exactly what
     * the video shows, even where a booking exists. Bookings are not deleted.
     */
    @JsonProperty("override_bookings")
    private boolean overrideBookings;

    public boolean isOverrideBookings() {
        return overrideBookings;
    }

    public void setOverrideBookings(boolean overrideBookings) {
        this.overrideBookings = overrideBookings;
    }

    public Integer getOccupied() {
        return occupied;
    }

    public void setOccupied(Integer occupied) {
        this.occupied = occupied;
    }

    public Integer getVacant() {
        return vacant;
    }

    public void setVacant(Integer vacant) {
        this.vacant = vacant;
    }

    public Integer getTotal() {
        return total;
    }

    public void setTotal(Integer total) {
        this.total = total;
    }

    public String getRestaurantId() {
        return restaurantId;
    }

    public void setRestaurantId(String restaurantId) {
        this.restaurantId = restaurantId;
    }

    /** True when occupied + vacant doesn't add up to total - almost always a bug upstream. */
    public boolean isInternallyConsistent() {
        return occupied != null && vacant != null && total != null
                && (occupied + vacant == total);
    }
}
