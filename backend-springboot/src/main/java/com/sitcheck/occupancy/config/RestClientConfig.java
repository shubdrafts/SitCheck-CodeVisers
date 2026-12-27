package com.sitcheck.occupancy.config;

import org.apache.hc.client5.http.config.RequestConfig;
import org.apache.hc.client5.http.impl.classic.HttpClients;
import org.apache.hc.core5.util.Timeout;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.client.HttpComponentsClientHttpRequestFactory;
import org.springframework.web.client.RestClient;

/**
 * Builds the {@link RestClient} used to talk to Supabase's PostgREST API,
 * with sane connect/read timeouts (the old Node service had none - a stuck
 * Supabase request would hang forever) and the two headers PostgREST
 * requires on every call.
 */
@Configuration
public class RestClientConfig {

    /**
     * Client for Google's Routes API (the in-app directions proxy). Separate
     * from the Supabase client because it needs a different base URL and
     * per-request auth headers - Routes authenticates with X-Goog-Api-Key,
     * not a bearer token.
     */
    @Bean
    public RestClient googleRoutesRestClient(GoogleMapsProperties mapsProperties) {
        RequestConfig requestConfig = RequestConfig.custom()
                .setConnectTimeout(Timeout.ofMilliseconds(mapsProperties.getConnectTimeoutMs()))
                .setResponseTimeout(Timeout.ofMilliseconds(mapsProperties.getReadTimeoutMs()))
                .build();

        var httpClient = HttpClients.custom()
                .setDefaultRequestConfig(requestConfig)
                .build();

        return RestClient.builder()
                .requestFactory(new HttpComponentsClientHttpRequestFactory(httpClient))
                .defaultHeader("Content-Type", "application/json")
                .build();
    }

    @Bean
    public RestClient supabaseRestClient(SupabaseProperties supabaseProperties) {
        RequestConfig requestConfig = RequestConfig.custom()
                .setConnectTimeout(Timeout.ofMilliseconds(supabaseProperties.getConnectTimeoutMs()))
                .setResponseTimeout(Timeout.ofMilliseconds(supabaseProperties.getReadTimeoutMs()))
                .build();

        var httpClient = HttpClients.custom()
                .setDefaultRequestConfig(requestConfig)
                .build();

        var requestFactory = new HttpComponentsClientHttpRequestFactory(httpClient);

        return RestClient.builder()
                .baseUrl(supabaseProperties.restBaseUrl())
                .requestFactory(requestFactory)
                .defaultHeader("apikey", supabaseProperties.getKey())
                .defaultHeader("Authorization", "Bearer " + supabaseProperties.getKey())
                .defaultHeader("Content-Type", "application/json")
                .build();
    }
}
