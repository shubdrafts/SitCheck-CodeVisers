package com.sitcheck.occupancy.config;

import org.springframework.boot.context.properties.ConfigurationProperties;

/**
 * Binds the {@code google.maps.*} properties used by the directions proxy.
 *
 * <p>Deliberately NOT {@code @Validated}/{@code @NotBlank}: unlike the Supabase
 * credentials, a missing Maps key must not stop the service booting. Occupancy
 * is the core feature; in-app directions are an extra. When the key is absent
 * the directions endpoint returns a clear 503 and everything else keeps
 * working.
 */
@ConfigurationProperties(prefix = "google.maps")
public class GoogleMapsProperties {

    /**
     * Google Maps Platform API key with the <b>Routes API</b> enabled.
     *
     * <p>This lives on the server rather than in the Flutter app for two
     * reasons: the Routes API is a web-service API, so it cannot be locked to
     * an Android package name + SHA-1 the way the Maps SDK key can; and
     * calling it straight from Flutter web is blocked by CORS, since Google
     * does not send CORS headers on the REST endpoint.
     */
    private String apiKey = "";

    private long connectTimeoutMs = 5000;
    private long readTimeoutMs = 8000;

    public String getApiKey() {
        return apiKey;
    }

    public void setApiKey(String apiKey) {
        this.apiKey = apiKey == null ? "" : apiKey.trim();
    }

    public long getConnectTimeoutMs() {
        return connectTimeoutMs;
    }

    public void setConnectTimeoutMs(long connectTimeoutMs) {
        this.connectTimeoutMs = connectTimeoutMs;
    }

    public long getReadTimeoutMs() {
        return readTimeoutMs;
    }

    public void setReadTimeoutMs(long readTimeoutMs) {
        this.readTimeoutMs = readTimeoutMs;
    }

    /** False when no key has been configured, or it is still a placeholder. */
    public boolean isConfigured() {
        return !apiKey.isBlank() && !apiKey.contains("PASTE_YOUR");
    }
}
