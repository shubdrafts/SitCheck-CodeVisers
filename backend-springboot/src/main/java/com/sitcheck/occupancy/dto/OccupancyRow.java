package com.sitcheck.occupancy.dto;

import com.fasterxml.jackson.annotation.JsonIgnoreProperties;
import com.fasterxml.jackson.annotation.JsonInclude;
import com.fasterxml.jackson.annotation.JsonProperty;

/**
 * Maps 1:1 to a row of Supabase's {@code table_occupancy} table, as returned
 * by / sent to PostgREST. Field names match the DB columns exactly
 * (snake_case only on restaurant_id - every other column is a single word).
 */
@JsonIgnoreProperties(ignoreUnknown = true)
@JsonInclude(JsonInclude.Include.NON_NULL)
public class OccupancyRow {

    private String id;
    private Integer occupied;
    private Integer vacant;
    private Integer total;
    private String timestamp;

    @JsonProperty("restaurant_id")
    private String restaurantId;

    public OccupancyRow() {
    }

    public OccupancyRow(Integer occupied, Integer vacant, Integer total, String restaurantId) {
        this.occupied = occupied;
        this.vacant = vacant;
        this.total = total;
        this.restaurantId = restaurantId;
    }

    public String getId() {
        return id;
    }

    public void setId(String id) {
        this.id = id;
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

    public String getTimestamp() {
        return timestamp;
    }

    public void setTimestamp(String timestamp) {
        this.timestamp = timestamp;
    }

    public String getRestaurantId() {
        return restaurantId;
    }

    public void setRestaurantId(String restaurantId) {
        this.restaurantId = restaurantId;
    }
}
