package xyz.sanchon.jgamedatabase.controller;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.Map;

/**
 * Versión desplegada. La fijan los build args APP_VERSION y APP_COMMIT de la imagen;
 * tools/desplegar.sh la comprueba tras levantar el contenedor y el healthcheck la usa.
 */
@RestController
public class VersionController {

    @GetMapping("/api/version")
    public Map<String, String> version() {
        return Map.of(
                "status", "ok",
                "version", envOr("APP_VERSION", "sin-version"),
                "commit", envOr("APP_COMMIT", ""));
    }

    private static String envOr(String name, String fallback) {
        String value = System.getenv(name);
        return value == null || value.isBlank() ? fallback : value;
    }
}
