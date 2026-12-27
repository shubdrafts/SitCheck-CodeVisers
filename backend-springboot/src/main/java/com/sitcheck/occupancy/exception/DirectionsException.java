package com.sitcheck.occupancy.exception;

import org.springframework.http.HttpStatus;

/**
 * Wraps any failure fetching a route from Google's Routes API, with the HTTP
 * status this service should answer the caller with.
 *
 * <p>Separate from {@link SupabaseException} on purpose: sharing that type
 * would log every Google failure as "Supabase call failed", which sends you
 * looking in the wrong place.
 */
public class DirectionsException extends RuntimeException {

    private final HttpStatus status;

    public DirectionsException(String message, HttpStatus status) {
        super(message);
        this.status = status;
    }

    public DirectionsException(String message, Throwable cause, HttpStatus status) {
        super(message, cause);
        this.status = status;
    }

    public HttpStatus getStatus() {
        return status;
    }
}
