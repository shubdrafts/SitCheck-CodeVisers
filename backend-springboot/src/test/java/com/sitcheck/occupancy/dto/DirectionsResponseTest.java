package com.sitcheck.occupancy.dto;

import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.Test;

import static org.assertj.core.api.Assertions.assertThat;

class DirectionsResponseTest {

    @Test
    void formatsDistanceInKilometresAboveOneKm() {
        assertThat(new DirectionsResponse("x", 22805, 0).distanceLabel()).isEqualTo("22.8 km");
    }

    @Test
    void formatsShortDistancesInMetres() {
        assertThat(new DirectionsResponse("x", 850, 0).distanceLabel()).isEqualTo("850 m");
    }

    @Test
    void formatsDurationBelowAnHourInMinutes() {
        assertThat(new DirectionsResponse("x", 0, 2163).durationLabel()).isEqualTo("36 min");
    }

    @Test
    void formatsDurationAboveAnHourWithHours() {
        assertThat(new DirectionsResponse("x", 0, 3900).durationLabel()).isEqualTo("1 hr 5 min");
        assertThat(new DirectionsResponse("x", 0, 3600).durationLabel()).isEqualTo("1 hr");
    }

    @Test
    void neverReportsZeroMinutesForAVeryShortHop() {
        assertThat(new DirectionsResponse("x", 0, 20).durationLabel()).isEqualTo("1 min");
    }

    @Test
    void serialisesTheComputedLabels() throws Exception {
        // Jackson only serialises a record's COMPONENTS, so without
        // @JsonProperty these two are silently missing from the payload and
        // the map banner renders blank where distance and time should be.
        // This test is what catches that regression.
        String json = new ObjectMapper()
                .writeValueAsString(new DirectionsResponse("abc", 22805, 2163));

        assertThat(json).contains("\"distanceLabel\":\"22.8 km\"");
        assertThat(json).contains("\"durationLabel\":\"36 min\"");
        assertThat(json).contains("\"encodedPolyline\":\"abc\"");
    }
}
