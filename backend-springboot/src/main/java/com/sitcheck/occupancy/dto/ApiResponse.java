package com.sitcheck.occupancy.dto;

import com.fasterxml.jackson.annotation.JsonInclude;

/**
 * Envelope matching the old Node backend's response shape exactly:
 * {@code {"success": true, "data": ...}} or
 * {@code {"success": false, "error": "...", "details": "..."}}.
 * Keeping this shape means zero changes are required on the Flutter side.
 */
@JsonInclude(JsonInclude.Include.NON_NULL)
public class ApiResponse<T> {

    private final boolean success;
    private final T data;
    private final String error;
    private final String details;

    private ApiResponse(boolean success, T data, String error, String details) {
        this.success = success;
        this.data = data;
        this.error = error;
        this.details = details;
    }

    public static <T> ApiResponse<T> ok(T data) {
        return new ApiResponse<>(true, data, null, null);
    }

    public static <T> ApiResponse<T> error(String error, String details) {
        return new ApiResponse<>(false, null, error, details);
    }

    public boolean isSuccess() {
        return success;
    }

    public T getData() {
        return data;
    }

    public String getError() {
        return error;
    }

    public String getDetails() {
        return details;
    }
}
