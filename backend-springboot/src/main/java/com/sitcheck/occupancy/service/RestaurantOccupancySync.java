package com.sitcheck.occupancy.service;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;
import org.springframework.web.client.RestClient;

import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;

/**
 * Pushes a live camera reading onto the restaurant row itself.
 *
 * <p>Without this the detector's numbers only ever reached the standalone
 * occupancy screen: the diner list, the map marker colours, the owner
 * dashboard and the availability donut all read
 * {@code restaurants.tables[]} / {@code occupancy_status}, which nothing
 * connected to the camera. Updating that one row makes every screen reflect
 * the live feed through the paths they already use - no per-screen polling
 * and no client changes.
 *
 * <p>Only runs when the feed id is a real {@code restaurants.id} UUID. The
 * legacy {@code 'demo-restaurant-123'} feed still records readings and is
 * simply not mirrored anywhere.
 */
@Service
public class RestaurantOccupancySync {

    private static final Logger log = LoggerFactory.getLogger(RestaurantOccupancySync.class);

    private static final String DEMO_AT = "demo_at";
    private static final String BEFORE_DEMO = "before_demo";

    private final RestClient supabaseRestClient;

    public RestaurantOccupancySync(RestClient supabaseRestClient) {
        this.supabaseRestClient = supabaseRestClient;
    }

    /**
     * Best-effort: a failure here must never fail the detector's POST, so
     * everything is caught and logged. The reading itself is already stored.
     *
     * @param overrideBookings demo video: show its values even on booked tables
     * @return whether the restaurant row was updated
     */
    public boolean sync(String restaurantId, int occupied, int total, boolean overrideBookings) {
        if (!isUuid(restaurantId)) {
            return false; // a camera-feed label, not a restaurant row
        }

        try {
            List<Map<String, Object>> rows = supabaseRestClient.get()
                    .uri("/restaurants?select=tables&id=eq." + restaurantId)
                    .retrieve()
                    .body(new org.springframework.core.ParameterizedTypeReference<>() {
                    });

            if (rows == null || rows.isEmpty()) {
                log.debug("No restaurant {} to mirror occupancy onto", restaurantId);
                return false;
            }

            Object tablesValue = rows.get(0).get("tables");
            if (!(tablesValue instanceof List<?> existing) || existing.isEmpty()) {
                log.debug("Restaurant {} has no tables to update", restaurantId);
                return false;
            }

            // Bookings are the AUTHORITY for which tables are spoken for.
            // Reading them here (rather than trusting whatever status is
            // already in the tables JSON) is what stops the camera erasing a
            // reservation: a diner is not the restaurant owner, so their
            // booking never reaches restaurants.tables - RLS blocks that
            // write - and the previous version therefore had nothing to
            // preserve and marked the table free again.
            // The demo video is the one exception: it overrides them on screen.
            Set<String> booked = overrideBookings ? Set.of() : fetchBookedTableIds(restaurantId);

            List<Map<String, Object>> updated = applyOccupancy(existing, occupied, booked);
            for (int i = 0; i < updated.size(); i++) {
                Map<String, Object> table = updated.get(i);
                if (overrideBookings) {
                    // First reading of a demo: remember how the table was, so
                    // endDemo() can put exactly that back.
                    table.putIfAbsent(BEFORE_DEMO, ((Map<?, ?>) existing.get(i)).get("status"));
                    // Tells the app not to lay bookings back on top. It carries
                    // a time so a detector that was killed stops counting.
                    table.put(DEMO_AT, Instant.now().toString());
                } else {
                    table.remove(BEFORE_DEMO);
                    table.remove(DEMO_AT);
                }
            }
            int effectiveTotal = total > 0 ? total : updated.size();

            supabaseRestClient.patch()
                    .uri("/restaurants?id=eq." + restaurantId)
                    .header("Prefer", "return=minimal")
                    .body(Map.of(
                            "tables", updated,
                            "occupancy_status", deriveStatus(occupied, effectiveTotal),
                            // Bumping updated_at is what makes the realtime
                            // stream fire and the app repaint.
                            "updated_at", Instant.now().toString()))
                    .retrieve()
                    .toBodilessEntity();

            log.debug("Mirrored {} occupied onto restaurant {}", occupied, restaurantId);
            return true;

        } catch (Exception e) {
            log.warn("Could not mirror occupancy onto restaurant {}: {}",
                    restaurantId, e.getMessage());
            return false;
        }
    }

    /**
     * Puts every table back to how it was just before the demo video started.
     * Does nothing when no demo has run since the last call.
     *
     * @return how many tables were put back
     */
    public int endDemo(String restaurantId) {
        List<Map<String, Object>> rows = supabaseRestClient.get()
                .uri("/restaurants?select=tables&id=eq." + restaurantId)
                .retrieve()
                .body(new org.springframework.core.ParameterizedTypeReference<>() {
                });
        if (rows == null || rows.isEmpty() || !(rows.get(0).get("tables") instanceof List<?> tables)) {
            return 0;
        }

        List<Map<String, Object>> restored = new ArrayList<>(tables.size());
        int changed = 0;
        int occupied = 0;
        for (Object item : tables) {
            Map<String, Object> copy = new java.util.LinkedHashMap<>();
            ((Map<?, ?>) item).forEach((k, v) -> copy.put(String.valueOf(k), v));
            copy.remove(DEMO_AT);
            Object before = copy.remove(BEFORE_DEMO);
            if (before != null) {
                copy.put("status", before);
                copy.put("last_updated", Instant.now().toString());
                changed++;
            }
            if ("occupied".equals(copy.get("status"))) {
                occupied++;
            }
            restored.add(copy);
        }
        if (changed == 0) {
            return 0;
        }

        supabaseRestClient.patch()
                .uri("/restaurants?id=eq." + restaurantId)
                .header("Prefer", "return=minimal")
                .body(Map.of(
                        "tables", restored,
                        "occupancy_status", deriveStatus(occupied, restored.size()),
                        "updated_at", Instant.now().toString()))
                .retrieve()
                .toBodilessEntity();
        return changed;
    }

    /**
     * Booked tables become {@code reserved}; the camera's occupied count is
     * then spread across whatever is left, and the remainder is available.
     *
     * <p>A booking is a human commitment - an empty chair on camera must not
     * silently cancel it, and equally a table someone reserved must not be
     * offered to the next diner.
     */
    private static List<Map<String, Object>> applyOccupancy(List<?> existing,
                                                            int occupied,
                                                            Set<String> booked) {
        List<Map<String, Object>> result = new ArrayList<>(existing.size());
        int remaining = Math.max(0, occupied);

        for (Object item : existing) {
            if (!(item instanceof Map<?, ?> table)) {
                continue;
            }
            Map<String, Object> copy = new java.util.LinkedHashMap<>();
            table.forEach((k, v) -> copy.put(String.valueOf(k), v));

            String id = String.valueOf(copy.get("id"));
            String label = String.valueOf(copy.get("label"));

            // bookings.table_id holds whichever of the two the client sent.
            if (booked.contains(id) || booked.contains(label)) {
                copy.put("status", "reserved");
            } else if (remaining > 0) {
                copy.put("status", "occupied");
                remaining--;
            } else {
                copy.put("status", "available");
            }
            copy.put("last_updated", Instant.now().toString());
            result.add(copy);
        }
        return result;
    }

    /**
     * Table ids with a live booking today. Cancelled and completed bookings
     * are excluded so a finished sitting frees the table again.
     */
    private Set<String> fetchBookedTableIds(String restaurantId) {
        try {
            String today = java.time.LocalDate.now().toString();
            List<Map<String, Object>> rows = supabaseRestClient.get()
                    .uri("/bookings?select=table_id&restaurant_id=eq." + restaurantId
                            + "&booking_date=eq." + today
                            + "&status=in.(pending,confirmed,reserved,occupied,checkedIn,checked_in)")
                    .retrieve()
                    .body(new org.springframework.core.ParameterizedTypeReference<>() {
                    });

            if (rows == null) {
                return Set.of();
            }
            Set<String> ids = new java.util.HashSet<>();
            for (Map<String, Object> row : rows) {
                Object id = row.get("table_id");
                if (id != null) {
                    ids.add(id.toString());
                }
            }
            return ids;
        } catch (Exception e) {
            // Never fail the reading over this - but do say so, because the
            // consequence is a booked table appearing free.
            log.warn("Could not read bookings for {}: {}", restaurantId, e.getMessage());
            return Set.of();
        }
    }

    /** Mirrors RestaurantService._deriveOccupancyStatus on the Flutter side. */
    private static String deriveStatus(int occupied, int total) {
        if (total <= 0) {
            return "empty";
        }
        double ratio = (double) occupied / total;
        if (ratio < 0.3) return "empty";
        if (ratio < 0.7) return "partial";
        return "full";
    }

    private static boolean isUuid(String value) {
        if (value == null || value.length() != 36) {
            return false;
        }
        try {
            UUID.fromString(value);
            return true;
        } catch (IllegalArgumentException e) {
            return false;
        }
    }
}
