package com.sitcheck.occupancy.service;

import com.sitcheck.occupancy.dto.OccupancyDataResponse;
import com.sitcheck.occupancy.dto.OccupancyRow;
import com.sitcheck.occupancy.dto.OccupancyUpdateRequest;
import com.sitcheck.occupancy.exception.SupabaseException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.core.ParameterizedTypeReference;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.web.client.ResourceAccessException;
import org.springframework.web.client.RestClient;
import org.springframework.web.client.RestClientResponseException;
import org.springframework.web.util.UriComponentsBuilder;

import java.time.Instant;
import java.util.List;
import java.util.Optional;
import java.util.concurrent.atomic.AtomicReference;

/**
 * Talks to Supabase's PostgREST API for the {@code table_occupancy} table.
 * Functionally replaces the Supabase calls the old Node backend made with
 * {@code @supabase/supabase-js}, plus:
 * <ul>
 *   <li>request validation (the old {@code POST /api/occupancy/update} accepted
 *       anything, including negative numbers or missing fields);</li>
 *   <li>the update endpoint now actually writes to Supabase - the old one only
 *       mutated an in-memory variable that nothing else ever read, so every
 *       "update" was silently lost on restart and never reflected in
 *       {@code GET /api/occupancy};</li>
 *   <li>a small last-known-good cache used only as a fallback if Supabase is
 *       briefly unreachable, so a flaky connection doesn't make the app show
 *       a hard error where the old code's in-memory fallback intended to help.</li>
 * </ul>
 */
@Service
public class OccupancyServiceImpl implements OccupancyService {

    private static final Logger log = LoggerFactory.getLogger(OccupancyServiceImpl.class);
    private static final String TABLE = "/table_occupancy";

    private final RestClient supabaseRestClient;
    private final RestaurantOccupancySync restaurantSync;

    /** Best-effort local fallback, keyed by restaurantId ("" for "no restaurant filter"). */
    private final java.util.concurrent.ConcurrentHashMap<String, AtomicReference<OccupancyDataResponse>> lastKnownGood =
            new java.util.concurrent.ConcurrentHashMap<>();

    public OccupancyServiceImpl(RestClient supabaseRestClient, RestaurantOccupancySync restaurantSync) {
        this.supabaseRestClient = supabaseRestClient;
        this.restaurantSync = restaurantSync;
    }

    @Override
    public OccupancyDataResponse getLatest(String restaurantId) {
        String cacheKey = restaurantId == null ? "" : restaurantId;
        try {
            String uri = UriComponentsBuilder.fromPath(TABLE)
                    .queryParam("select", "*")
                    .queryParam("order", "timestamp.desc")
                    .queryParam("limit", 1)
                    .queryParamIfPresent("restaurant_id",
                            Optional.ofNullable(restaurantId).filter(id -> !id.isBlank()).map(id -> "eq." + id))
                    .build()
                    .toUriString();

            List<OccupancyRow> rows = supabaseRestClient.get()
                    .uri(uri)
                    .retrieve()
                    .body(new ParameterizedTypeReference<List<OccupancyRow>>() {
                    });

            OccupancyDataResponse response = (rows == null || rows.isEmpty())
                    ? OccupancyDataResponse.empty()
                    : OccupancyDataResponse.of(rows.get(0));

            lastKnownGood.computeIfAbsent(cacheKey, k -> new AtomicReference<>()).set(response);
            return response;

        } catch (RestClientResponseException e) {
            throw new SupabaseException("Failed to fetch occupancy from Supabase",
                    e, HttpStatus.valueOf(e.getStatusCode().value()));
        } catch (ResourceAccessException e) {
            log.warn("Supabase unreachable while fetching occupancy for '{}', trying local fallback", cacheKey);
            AtomicReference<OccupancyDataResponse> cached = lastKnownGood.get(cacheKey);
            if (cached != null && cached.get() != null) {
                return cached.get();
            }
            throw new SupabaseException("Could not reach Supabase and no cached value is available",
                    e, HttpStatus.SERVICE_UNAVAILABLE);
        }
    }

    @Override
    public List<OccupancyRow> getHistory(int limit) {
        try {
            String uri = UriComponentsBuilder.fromPath(TABLE)
                    .queryParam("select", "*")
                    .queryParam("order", "timestamp.desc")
                    .queryParam("limit", limit)
                    .build()
                    .toUriString();

            List<OccupancyRow> rows = supabaseRestClient.get()
                    .uri(uri)
                    .retrieve()
                    .body(new ParameterizedTypeReference<List<OccupancyRow>>() {
                    });
            return rows == null ? List.of() : rows;

        } catch (RestClientResponseException e) {
            throw new SupabaseException("Failed to fetch occupancy history from Supabase",
                    e, HttpStatus.valueOf(e.getStatusCode().value()));
        } catch (ResourceAccessException e) {
            throw new SupabaseException("Could not reach Supabase", e, HttpStatus.SERVICE_UNAVAILABLE);
        }
    }

    @Override
    public int endDemo(String restaurantId) {
        try {
            return restaurantSync.endDemo(restaurantId);
        } catch (RestClientResponseException e) {
            throw new SupabaseException("Could not restore the restaurant's tables",
                    e, HttpStatus.valueOf(e.getStatusCode().value()));
        } catch (ResourceAccessException e) {
            throw new SupabaseException("Could not reach Supabase", e, HttpStatus.SERVICE_UNAVAILABLE);
        }
    }

    @Override
    public OccupancyRow recordUpdate(OccupancyUpdateRequest request) {
        if (!request.isInternallyConsistent()) {
            log.warn("occupied ({}) + vacant ({}) != total ({}) for restaurant '{}' - storing anyway, "
                            + "but the detection script likely has a counting bug",
                    request.getOccupied(), request.getVacant(), request.getTotal(), request.getRestaurantId());
        }

        OccupancyRow toInsert = new OccupancyRow(
                request.getOccupied(), request.getVacant(), request.getTotal(), request.getRestaurantId());

        try {
            List<OccupancyRow> inserted = supabaseRestClient.post()
                    .uri(TABLE)
                    .header("Prefer", "return=representation")
                    .body(List.of(toInsert))
                    .retrieve()
                    .body(new ParameterizedTypeReference<List<OccupancyRow>>() {
                    });

            OccupancyRow saved = (inserted == null || inserted.isEmpty()) ? toInsert : inserted.get(0);
            if (saved.getTimestamp() == null) {
                saved.setTimestamp(Instant.now().toString());
            }

            lastKnownGood
                    .computeIfAbsent(request.getRestaurantId(), k -> new AtomicReference<>())
                    .set(OccupancyDataResponse.of(saved));

            log.info("Recorded occupancy for restaurant '{}': {} occupied / {} vacant / {} total",
                    request.getRestaurantId(), request.getOccupied(), request.getVacant(), request.getTotal());

            // Mirror onto the restaurant row so the diner list, map markers,
            // owner dashboard and availability donut all follow the camera.
            // Best-effort by design: a failure here must not fail the write
            // the detector just made.
            restaurantSync.sync(request.getRestaurantId(),
                    request.getOccupied(), request.getTotal(), request.isOverrideBookings());

            return saved;

        } catch (RestClientResponseException e) {
            throw new SupabaseException(
                    "Supabase rejected the occupancy write (check the table_occupancy insert policy)",
                    e, HttpStatus.valueOf(e.getStatusCode().value()));
        } catch (ResourceAccessException e) {
            throw new SupabaseException("Could not reach Supabase to record the update", e, HttpStatus.SERVICE_UNAVAILABLE);
        }
    }
}
