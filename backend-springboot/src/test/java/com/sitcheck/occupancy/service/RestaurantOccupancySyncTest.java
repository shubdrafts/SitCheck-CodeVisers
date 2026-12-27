package com.sitcheck.occupancy.service;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.http.HttpMethod;
import org.springframework.http.MediaType;
import org.springframework.test.web.client.MockRestServiceServer;
import org.springframework.web.client.RestClient;

import static org.assertj.core.api.Assertions.assertThat;
import static org.hamcrest.Matchers.containsString;
import static org.springframework.test.web.client.match.MockRestRequestMatchers.jsonPath;
import static org.springframework.test.web.client.match.MockRestRequestMatchers.method;
import static org.springframework.test.web.client.match.MockRestRequestMatchers.requestTo;
import static org.springframework.test.web.client.response.MockRestResponseCreators.withSuccess;

class RestaurantOccupancySyncTest {

    private static final String ID = "e421279f-e321-4077-b603-9726798e7cc4";
    private MockRestServiceServer server;
    private RestaurantOccupancySync sync;

    @BeforeEach
    void setUp() {
        RestClient.Builder builder = RestClient.builder().baseUrl("http://sim.test");
        server = MockRestServiceServer.bindTo(builder).build();
        sync = new RestaurantOccupancySync(builder.build());
        server.expect(requestTo(containsString("/restaurants?select=tables")))
                .andRespond(withSuccess("""
                        [{"tables":[{"id":"t1","label":"T1","status":"available",
                                     "demo_at":"2026-01-01T00:00:00Z","before_demo":"reserved"},
                                    {"id":"t2","label":"T2","status":"occupied"},{"id":"t3","label":"T3","status":"available"}]}]
                        """, MediaType.APPLICATION_JSON));
    }

    @Test
    void demoVideo_overridesBookedTables_andMarksThem() {
        // No bookings request is expected at all.
        server.expect(requestTo(containsString("/restaurants?id="))).andExpect(method(HttpMethod.PATCH))
                .andExpect(jsonPath("$.tables[0].status").value("occupied"))
                .andExpect(jsonPath("$.tables[1].status").value("available"))
                .andExpect(jsonPath("$.tables[2].status").value("available"))
                .andExpect(jsonPath("$.tables[2].demo_at").exists())
                // Remembered once: a later reading must not replace it.
                .andExpect(jsonPath("$.tables[0].before_demo").value("reserved"))
                .andExpect(jsonPath("$.tables[1].before_demo").value("occupied"))
                .andRespond(withSuccess());

        assertThat(sync.sync(ID, 1, 3, true)).isTrue();
        server.verify();
    }

    @Test
    void otherwise_bookedTablesStayReserved_andTheDemoMarkIsCleared() {
        server.expect(requestTo(containsString("/bookings")))
                .andRespond(withSuccess("[{\"table_id\":\"t1\"}]", MediaType.APPLICATION_JSON));
        server.expect(requestTo(containsString("/restaurants?id="))).andExpect(method(HttpMethod.PATCH))
                .andExpect(jsonPath("$.tables[0].status").value("reserved"))
                .andExpect(jsonPath("$.tables[0].demo_at").doesNotExist())
                .andExpect(jsonPath("$.tables[0].before_demo").doesNotExist())
                .andExpect(jsonPath("$.tables[1].status").value("occupied"))
                .andRespond(withSuccess());

        assertThat(sync.sync(ID, 1, 3, false)).isTrue();
        server.verify();
    }

    @Test
    void endDemo_restoresTheStateFromBeforeTheVideo() {
        server.expect(requestTo(containsString("/restaurants?id="))).andExpect(method(HttpMethod.PATCH))
                .andExpect(jsonPath("$.tables[0].status").value("reserved"))
                .andExpect(jsonPath("$.tables[0].demo_at").doesNotExist())
                .andExpect(jsonPath("$.tables[0].before_demo").doesNotExist())
                .andExpect(jsonPath("$.tables[1].status").value("occupied"))
                .andExpect(jsonPath("$.occupancy_status").value("partial"))
                .andRespond(withSuccess());

        assertThat(sync.endDemo(ID)).isEqualTo(1);
        server.verify();
    }

    @Test
    void endDemo_changesNothing_whenNoDemoHasRun() {
        server.reset();
        server.expect(requestTo(containsString("/restaurants?select=tables")))
                .andRespond(withSuccess("[{\"tables\":[{\"id\":\"t1\",\"status\":\"occupied\"}]}]",
                        MediaType.APPLICATION_JSON));

        assertThat(sync.endDemo(ID)).isZero();
        server.verify();
    }
}
