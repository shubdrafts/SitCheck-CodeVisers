package com.sitcheck.occupancy.exception;

import com.sitcheck.occupancy.dto.ApiResponse;
import jakarta.validation.ConstraintViolationException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.http.converter.HttpMessageNotReadableException;
import org.springframework.validation.FieldError;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.MissingServletRequestParameterException;
import org.springframework.web.method.annotation.MethodArgumentTypeMismatchException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;
import org.springframework.web.servlet.resource.NoResourceFoundException;

import java.util.stream.Collectors;

/**
 * Turns every failure mode into the same predictable JSON envelope
 * ({@code {"success": false, "error": ..., "details": ...}}) with an
 * appropriate HTTP status, instead of letting Spring's default HTML error
 * page or a bare 500 leak through - the old Node backend only had a single
 * catch-all "Something went wrong!" handler and no request validation at all.
 */
@RestControllerAdvice
public class GlobalExceptionHandler {

    private static final Logger log = LoggerFactory.getLogger(GlobalExceptionHandler.class);

    @ExceptionHandler(MethodArgumentNotValidException.class)
    public ResponseEntity<ApiResponse<Void>> handleValidation(MethodArgumentNotValidException ex) {
        String details = ex.getBindingResult().getFieldErrors().stream()
                .map(FieldError::getDefaultMessage)
                .collect(Collectors.joining("; "));
        log.warn("Rejected invalid request: {}", details);
        return ResponseEntity.badRequest().body(ApiResponse.<Void>error("Invalid request", details));
    }

    @ExceptionHandler(SupabaseException.class)
    public ResponseEntity<ApiResponse<Void>> handleSupabase(SupabaseException ex) {
        log.error("Supabase call failed: {}", ex.getMessage(), ex);
        return ResponseEntity.status(ex.getStatus())
                .body(ApiResponse.<Void>error(ex.getMessage(), rootCauseMessage(ex)));
    }

    @ExceptionHandler(DirectionsException.class)
    public ResponseEntity<ApiResponse<Void>> handleDirections(DirectionsException ex) {
        log.error("Directions lookup failed: {}", ex.getMessage(), ex);
        return ResponseEntity.status(ex.getStatus())
                .body(ApiResponse.<Void>error(ex.getMessage(), rootCauseMessage(ex)));
    }

    /**
     * @Min/@Max on a @RequestParam raises this, not MethodArgumentNotValid.
     * Without its own handler a latitude of 999 fell through to the catch-all
     * and came back as a 500 - which reads as "the server is broken" when the
     * caller simply sent nonsense.
     */
    @ExceptionHandler(ConstraintViolationException.class)
    public ResponseEntity<ApiResponse<Void>> handleConstraint(ConstraintViolationException ex) {
        String details = ex.getConstraintViolations().stream()
                .map(v -> v.getPropertyPath() + " " + v.getMessage())
                .collect(Collectors.joining("; "));
        log.warn("Rejected invalid parameters: {}", details);
        return ResponseEntity.badRequest().body(ApiResponse.<Void>error("Invalid request", details));
    }

    /**
     * A body that isn't valid JSON (or doesn't fit the DTO) is the caller's
     * mistake too. Without this it fell through to the catch-all as a 500,
     * which makes a typo in the detector's payload look like a server fault.
     */
    @ExceptionHandler(HttpMessageNotReadableException.class)
    public ResponseEntity<ApiResponse<Void>> handleUnreadableBody(HttpMessageNotReadableException ex) {
        log.warn("Rejected unreadable request body: {}", ex.getMessage());
        return ResponseEntity.badRequest()
                .body(ApiResponse.<Void>error("Invalid request", "Request body is not valid JSON"));
    }

    /**
     * A missing or unparseable @RequestParam is the caller's mistake, so it
     * gets a 400 with the offending parameter named - not an opaque 500.
     */
    @ExceptionHandler({MissingServletRequestParameterException.class,
                       MethodArgumentTypeMismatchException.class})
    public ResponseEntity<ApiResponse<Void>> handleBadParameter(Exception ex) {
        String details = ex instanceof MissingServletRequestParameterException missing
                ? "Missing required parameter: " + missing.getParameterName()
                : ex.getMessage();
        log.warn("Rejected request: {}", details);
        return ResponseEntity.badRequest().body(ApiResponse.<Void>error("Invalid request", details));
    }

    /**
     * An unknown path is a 404, not a 500. Without this the catch-all below
     * turned every typo'd URL into "Something went wrong", which sends you
     * hunting for a server fault that isn't there.
     */
    @ExceptionHandler(NoResourceFoundException.class)
    public ResponseEntity<ApiResponse<Void>> handleNotFound(NoResourceFoundException ex) {
        log.warn("No handler for {}", ex.getResourcePath());
        return ResponseEntity.status(HttpStatus.NOT_FOUND)
                .body(ApiResponse.<Void>error("Not found", ex.getResourcePath()));
    }

    @ExceptionHandler(Exception.class)
    public ResponseEntity<ApiResponse<Void>> handleUnexpected(Exception ex) {
        log.error("Unexpected error handling request", ex);
        return ResponseEntity.status(HttpStatus.INTERNAL_SERVER_ERROR)
                .body(ApiResponse.<Void>error("Something went wrong", "An unexpected error occurred"));
    }

    private String rootCauseMessage(Throwable ex) {
        Throwable cause = ex.getCause();
        return cause != null ? cause.getMessage() : ex.getMessage();
    }
}
