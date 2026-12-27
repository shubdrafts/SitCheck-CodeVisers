package com.sitcheck.occupancy.service;

import com.sitcheck.occupancy.dto.OccupancyDataResponse;
import com.sitcheck.occupancy.dto.OccupancyRow;
import com.sitcheck.occupancy.dto.OccupancyUpdateRequest;
import com.sitcheck.occupancy.exception.SupabaseException;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.http.MediaType;
import org.springframework.test.web.client.MockRestServiceServer;
import org.springframework.web.client.RestClient;

import java.io.IOException;
import java.net.Socket;
import java.util.List;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.springframework.test.web.client.match.MockRestRequestMatchers.*;
import static org.springframework.test.web.client.response.MockRestResponseCreators.*;

class OccupancyServiceImplTest {

    private static final String BASE_URL = "https://example.supabase.co/rest/v1";

    private MockRestServiceServer mockServer;
    private OccupancyServiceImpl service;

    @BeforeEach
    void setUp() {
        RestClient.Builder builder = RestClient.builder().baseUrl(BASE_URL);
        mockServer = MockRestServiceServer.bindTo(builder).build();
        // A no-op sync: these tests cover the occupancy read/write path, and a
        // real sync would fire extra Supabase calls that MockRestServiceServer
        // has no expectations for.
        service = new OccupancyServiceImpl(builder.build(),
                new RestaurantOccupancySync(builder.build()) {
                    @Override
                    public boolean sync(String restaurantId, int occupied, int total,
                                        boolean overrideBookings) {
                        return true;
                    }
                });
    }

    @Test
    void getLatest_returnsMappedRow_whenSupabaseHasData() {
        mockServer.expect(requestTo(org.hamcrest.Matchers.containsString("/table_occupancy")))
                .andExpect(method(org.springframework.http.HttpMethod.GET))
                .andRespond(withSuccess("""
                        [{"id":"1","occupied":2,"vacant":1,"total":3,
                          "timestamp":"2026-08-24T10:00:00Z","restaurant_id":"demo-restaurant-123"}]
                        """, MediaType.APPLICATION_JSON));

        OccupancyDataResponse result = service.getLatest("demo-restaurant-123");

        assertThat(result.getOccupied()).isEqualTo(2);
        assertThat(result.getVacant()).isEqualTo(1);
        assertThat(result.getTotal()).isEqualTo(3);
        assertThat(result.getLastUpdated()).isEqualTo("2026-08-24T10:00:00Z");
    }

    @Test
    void getLatest_returnsZeros_whenSupabaseHasNoRows() {
        mockServer.expect(requestTo(org.hamcrest.Matchers.containsString("/table_occupancy")))
                .andRespond(withSuccess("[]", MediaType.APPLICATION_JSON));

        OccupancyDataResponse result = service.getLatest(null);

        assertThat(result.getOccupied()).isEqualTo(0);
        assertThat(result.getVacant()).isEqualTo(0);
        assertThat(result.getTotal()).isEqualTo(0);
        assertThat(result.getTimestamp()).isNull();
    }

    @Test
    void getLatest_fallsBackToLastKnownGood_whenSupabaseUnreachableAfterAPriorSuccess() {
        // MockRestServiceServer's default expectation manager requires EVERY
        // expectation to be declared before the first actual request is made,
        // so both are queued up front. They are then matched in declaration
        // order: first call succeeds, second fails.

        // First call succeeds and populates the cache.
        mockServer.expect(requestTo(org.hamcrest.Matchers.containsString("/table_occupancy")))
                .andRespond(withSuccess("""
                        [{"occupied":5,"vacant":0,"total":5,"timestamp":"2026-08-24T10:00:00Z"}]
                        """, MediaType.APPLICATION_JSON));

        // Second call fails at the network layer.
        mockServer.expect(requestTo(org.hamcrest.Matchers.containsString("/table_occupancy")))
                .andRespond(request -> {
                    throw new IOException("simulated network failure");
                });

        service.getLatest("demo-restaurant-123");

        OccupancyDataResponse fallback = service.getLatest("demo-restaurant-123");
        assertThat(fallback.getOccupied()).isEqualTo(5);
    }

    @Test
    void getLatest_throwsSupabaseException_whenUnreachableWithNoCache() {
        mockServer.expect(requestTo(org.hamcrest.Matchers.containsString("/table_occupancy")))
                .andRespond(request -> {
                    throw new IOException("simulated network failure");
                });

        assertThatThrownBy(() -> service.getLatest("never-seen-before"))
                .isInstanceOf(SupabaseException.class);
    }

    @Test
    void getHistory_returnsRowsInDescendingOrder() {
        mockServer.expect(requestTo(org.hamcrest.Matchers.containsString("limit=5")))
                .andRespond(withSuccess("""
                        [{"occupied":1,"vacant":2,"total":3,"timestamp":"2026-08-24T10:00:00Z"},
                         {"occupied":0,"vacant":3,"total":3,"timestamp":"2026-08-24T09:00:00Z"}]
                        """, MediaType.APPLICATION_JSON));

        List<OccupancyRow> history = service.getHistory(5);

        assertThat(history).hasSize(2);
        assertThat(history.get(0).getTimestamp()).isEqualTo("2026-08-24T10:00:00Z");
    }

    @Test
    void recordUpdate_postsToSupabaseAndReturnsSavedRow() {
        mockServer.expect(requestTo(org.hamcrest.Matchers.containsString("/table_occupancy")))
                .andExpect(method(org.springframework.http.HttpMethod.POST))
                .andExpect(header("Prefer", "return=representation"))
                .andExpect(jsonPath("$[0].occupied", org.hamcrest.Matchers.is(2)))
                .andExpect(jsonPath("$[0].restaurant_id", org.hamcrest.Matchers.is("demo-restaurant-123")))
                .andRespond(withSuccess("""
                        [{"id":"99","occupied":2,"vacant":1,"total":3,
                          "timestamp":"2026-08-24T11:00:00Z","restaurant_id":"demo-restaurant-123"}]
                        """, MediaType.APPLICATION_JSON));

        OccupancyUpdateRequest request = new OccupancyUpdateRequest();
        request.setOccupied(2);
        request.setVacant(1);
        request.setTotal(3);
        request.setRestaurantId("demo-restaurant-123");

        OccupancyRow saved = service.recordUpdate(request);

        assertThat(saved.getId()).isEqualTo("99");
        assertThat(saved.getOccupied()).isEqualTo(2);
    }

    @Test
    void recordUpdate_wrapsSupabaseRejection() {
        mockServer.expect(requestTo(org.hamcrest.Matchers.containsString("/table_occupancy")))
                .andRespond(withStatus(org.springframework.http.HttpStatus.FORBIDDEN)
                        .contentType(MediaType.APPLICATION_JSON)
                        .body("{\"message\":\"RLS policy violation\"}"));

        OccupancyUpdateRequest request = new OccupancyUpdateRequest();
        request.setOccupied(1);
        request.setVacant(1);
        request.setTotal(2);
        request.setRestaurantId("demo-restaurant-123");

        assertThatThrownBy(() -> service.recordUpdate(request))
                .isInstanceOf(SupabaseException.class)
                .hasMessageContaining("insert policy");
    }
}
