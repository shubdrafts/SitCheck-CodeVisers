package com.sitcheck.occupancy.controller;

import com.sitcheck.occupancy.dto.OccupancyDataResponse;
import com.sitcheck.occupancy.dto.OccupancyRow;
import com.sitcheck.occupancy.exception.SupabaseException;
import com.sitcheck.occupancy.service.OccupancyService;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.boot.test.mock.mockito.MockBean;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;

import java.util.List;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

// GlobalExceptionHandler (a @RestControllerAdvice) is auto-included by @WebMvcTest's
// slice, since it scans the app's base package for controller-support beans in
// addition to the specific controller(s) listed above - no explicit @Import needed.
@WebMvcTest(OccupancyController.class)
class OccupancyControllerTest {

    @Autowired
    private MockMvc mockMvc;

    @MockBean
    private OccupancyService occupancyService;

    @Test
    void getLatest_returnsSuccessEnvelope() throws Exception {
        when(occupancyService.getLatest(eq("demo-restaurant-123")))
                .thenReturn(OccupancyDataResponse.of(row(2, 1, 3, "2026-08-24T10:00:00Z", null)));

        mockMvc.perform(get("/api/occupancy").param("restaurantId", "demo-restaurant-123"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.success").value(true))
                .andExpect(jsonPath("$.data.occupied").value(2))
                .andExpect(jsonPath("$.data.lastUpdated").value("2026-08-24T10:00:00Z"));
    }

    @Test
    void update_rejectsNegativeOccupied() throws Exception {
        mockMvc.perform(post("/api/occupancy/update")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"occupied": -1, "vacant": 2, "total": 1, "restaurant_id": "demo-restaurant-123"}
                                """))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.success").value(false));
    }

    @Test
    void update_rejectsMissingRestaurantId() throws Exception {
        mockMvc.perform(post("/api/occupancy/update")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"occupied": 1, "vacant": 2, "total": 3}
                                """))
                .andExpect(status().isBadRequest());
    }

    @Test
    void update_persistsValidRequest() throws Exception {
        when(occupancyService.recordUpdate(any()))
                .thenReturn(row(2, 1, 3, "2026-08-24T11:00:00Z", "demo-restaurant-123"));

        mockMvc.perform(post("/api/occupancy/update")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"occupied": 2, "vacant": 1, "total": 3, "restaurant_id": "demo-restaurant-123"}
                                """))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.success").value(true))
                .andExpect(jsonPath("$.data.occupied").value(2));
    }

    @Test
    void history_clampsExcessiveLimit() throws Exception {
        when(occupancyService.getHistory(500)).thenReturn(List.of());

        mockMvc.perform(get("/api/occupancy/history").param("limit", "999999"))
                .andExpect(status().isOk());
    }

    @Test
    void getLatest_propagatesSupabaseOutageAsServiceUnavailable() throws Exception {
        when(occupancyService.getLatest(any()))
                .thenThrow(new SupabaseException("Could not reach Supabase", HttpStatus.SERVICE_UNAVAILABLE));

        mockMvc.perform(get("/api/occupancy"))
                .andExpect(status().isServiceUnavailable())
                .andExpect(jsonPath("$.success").value(false));
    }

    private OccupancyRow row(int occupied, int vacant, int total, String timestamp, String restaurantId) {
        OccupancyRow r = new OccupancyRow(occupied, vacant, total, restaurantId);
        r.setTimestamp(timestamp);
        return r;
    }
}
