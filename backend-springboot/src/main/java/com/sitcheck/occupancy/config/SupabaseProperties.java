package com.sitcheck.occupancy.config;

import jakarta.validation.constraints.NotBlank;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.validation.annotation.Validated;

/**
 * Binds the {@code supabase.*} properties (backed by SUPABASE_URL / SUPABASE_KEY
 * environment variables - the same two values the old Node backend read from
 * its .env file).
 */
@Validated
@ConfigurationProperties(prefix = "supabase")
public class SupabaseProperties {

    /** Base project URL, e.g. https://xxxxxxxx.supabase.co (no trailing slash). */
    @NotBlank(message = "SUPABASE_URL environment variable must be set")
    private String url;

    /** Supabase anon (or service-role) API key, sent as both apikey and Bearer token. */
    @NotBlank(message = "SUPABASE_KEY environment variable must be set")
    private String key;

    private long connectTimeoutMs = 5000;
    private long readTimeoutMs = 8000;

    public String getUrl() {
        return url;
    }

    public void setUrl(String url) {
        // Trim any trailing slash so "${url}/rest/v1/..." never ends up with "//".
        this.url = url == null ? null : url.replaceAll("/+$", "");
    }

    public String getKey() {
        return key;
    }

    public void setKey(String key) {
        this.key = key;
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

    /** REST base for PostgREST calls, e.g. https://xxxx.supabase.co/rest/v1 */
    public String restBaseUrl() {
        return url + "/rest/v1";
    }
}
