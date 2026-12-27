package com.sitcheck.occupancy.exception;

import org.springframework.http.HttpStatus;

/**
 * Wraps any failure talking to Supabase (network error, timeout, PostgREST
 * rejecting the request because of RLS, bad status code, ...) with the HTTP
 * status this service should answer the caller with.
 */
public class SupabaseException extends RuntimeException {

    private final HttpStatus status;

    public SupabaseException(String message, HttpStatus status) {
        super(message);
        this.status = status;
    }

    public SupabaseException(String message, Throwable cause, HttpStatus status) {
        super(message, cause);
        this.status = status;
    }

    public HttpStatus getStatus() {
        return status;
    }
}
