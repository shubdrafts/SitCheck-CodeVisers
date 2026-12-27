package com.sitcheck.occupancy.config;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Configuration;
import org.springframework.web.servlet.config.annotation.CorsRegistry;
import org.springframework.web.servlet.config.annotation.WebMvcConfigurer;

/**
 * CORS setup. Only matters for browser clients (Flutter web); native mobile
 * HTTP calls are never subject to CORS. Origins are configurable via
 * app.cors.allowed-origins / CORS_ALLOWED_ORIGINS so this can be locked down
 * per environment instead of the old backend's unconditional {@code cors()}
 * (which allowed every origin, unconditionally, with no way to restrict it).
 */
@Configuration
public class WebConfig implements WebMvcConfigurer {

    private final String[] allowedOrigins;

    public WebConfig(@Value("${app.cors.allowed-origins:*}") String allowedOriginsProp) {
        this.allowedOrigins = allowedOriginsProp.split("\\s*,\\s*");
    }

    @Override
    public void addCorsMappings(CorsRegistry registry) {
        registry.addMapping("/**")
                .allowedOrigins(allowedOrigins)
                .allowedMethods("GET", "POST", "OPTIONS")
                .allowedHeaders("*")
                .maxAge(3600);
    }
}
