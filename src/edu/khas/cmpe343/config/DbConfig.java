package edu.khas.cmpe343.config;

import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Locale;
import java.util.Objects;
import java.util.Optional;
import java.util.Properties;
import java.util.Set;

/**
 * Immutable MySQL connection settings with strict safety checks for isolated test schemas.
 *
 * <p>Passwords are never written to {@link #toString()} or exception messages.</p>
 */
public final class DbConfig {

    /** Mandatory prefix for disposable test schemas to prevent accidental writes to shared databases. */
    public static final String ISOLATED_TEST_PREFIX = "cmpe343_test_";

    private static final Set<String> FORBIDDEN_TEST_SCHEMAS = Set.of(
            "cmpe343",
            "mysql",
            "sys",
            "information_schema",
            "performance_schema"
    );

    private static final String SCHEMA_NAME_PATTERN = "^[A-Za-z0-9_]{1,64}$";

    private final String host;
    private final int port;
    private final String databaseName;
    private final String username;
    private final String password;
    private final int connectTimeoutMs;

    /**
     * Creates a database configuration.
     *
     * @param host MySQL host name
     * @param port MySQL TCP port
     * @param databaseName target MySQL schema name
     * @param username MySQL user name
     * @param password MySQL password (never logged)
     * @param connectTimeoutMs connection timeout in milliseconds
     */
    public DbConfig(String host,
                    int port,
                    String databaseName,
                    String username,
                    String password,
                    int connectTimeoutMs) {
        if (host == null || host.isBlank()) {
            throw new IllegalArgumentException("Database host cannot be blank.");
        }
        if (port < 1 || port > 65535) {
            throw new IllegalArgumentException("Database port must be between 1 and 65535.");
        }
        if (databaseName == null || !databaseName.matches(SCHEMA_NAME_PATTERN)) {
            throw new IllegalArgumentException("Database schema name contains invalid characters.");
        }
        if (username == null || username.isBlank()) {
            throw new IllegalArgumentException("Database username cannot be blank.");
        }
        if (connectTimeoutMs <= 0) {
            throw new IllegalArgumentException("Connection timeout must be positive.");
        }
        this.host = host.trim();
        this.port = port;
        this.databaseName = databaseName.trim();
        this.username = username.trim();
        this.password = Objects.requireNonNull(password, "password");
        this.connectTimeoutMs = connectTimeoutMs;
    }

    /**
     * Creates a configuration targeting a verified disposable test schema.
     *
     * @param host MySQL host name
     * @param port MySQL TCP port
     * @param databaseName disposable schema starting with {@link #ISOLATED_TEST_PREFIX}
     * @param username MySQL username
     * @param password MySQL password
     * @return validated isolated test configuration
     */
    public static DbConfig forIsolatedTest(String host,
                                           int port,
                                           String databaseName,
                                           String username,
                                           String password) {
        requireIsolatedTestSchemaName(databaseName);
        return new DbConfig(host, port, databaseName, username, password, 5000);
    }

    /**
     * Loads an explicitly configured isolated test database connection from system properties
     * ({@code cmpe343.test.db.*}) or environment variables ({@code CMPE343_TEST_DB_*}).
     *
     * <p>Never falls back to {@code cmpe343} or any non-test database. Returns empty when no
     * explicit isolated test database name is configured.</p>
     *
     * @return validated test configuration, or empty if unconfigured
     */
    public static Optional<DbConfig> loadIsolatedTestFromEnvironment() {
        String dbName = resolve("cmpe343.test.db.name", "CMPE343_TEST_DB_NAME", null);
        if (dbName == null || dbName.isBlank()) {
            return Optional.empty();
        }
        requireIsolatedTestSchemaName(dbName);
        String host = resolve("cmpe343.test.db.host", "CMPE343_TEST_DB_HOST", "localhost");
        int port = Integer.parseInt(resolve("cmpe343.test.db.port", "CMPE343_TEST_DB_PORT", "3306"));
        String user = resolve("cmpe343.test.db.user", "CMPE343_TEST_DB_USER", null);
        String pass = resolve("cmpe343.test.db.password", "CMPE343_TEST_DB_PASSWORD", null);
        if (user == null || user.isBlank() || pass == null) {
            throw new IllegalStateException(
                    "Isolated test schema is configured, but test database credentials are incomplete.");
        }
        return Optional.of(forIsolatedTest(host, port, dbName, user, pass));
    }

    /**
     * Loads application database settings from an optional local properties file, overridden by
     * environment variables and JVM system properties.
     *
     * @param localPropertiesFile optional path to a local untracked properties file
     * @return configured {@link DbConfig} if database name, user and password are present
     * @throws IOException if the specified properties file exists but cannot be read
     */
    public static Optional<DbConfig> loadApplicationConfig(Path localPropertiesFile) throws IOException {
        Properties props = new Properties();
        if (localPropertiesFile != null && Files.isRegularFile(localPropertiesFile)) {
            try (InputStream in = Files.newInputStream(localPropertiesFile)) {
                props.load(in);
            }
        }
        String dbName = resolve("cmpe343.db.name", "CMPE343_DB_NAME", props.getProperty("cmpe343.db.name"));
        String user = resolve("cmpe343.db.user", "CMPE343_DB_USER", props.getProperty("cmpe343.db.user"));
        String pass = resolve("cmpe343.db.password", "CMPE343_DB_PASSWORD", props.getProperty("cmpe343.db.password"));
        if (dbName == null || dbName.isBlank() || user == null || user.isBlank() || pass == null) {
            return Optional.empty();
        }
        String host = resolve("cmpe343.db.host", "CMPE343_DB_HOST",
                props.getProperty("cmpe343.db.host", "localhost"));
        int port = Integer.parseInt(resolve("cmpe343.db.port", "CMPE343_DB_PORT",
                props.getProperty("cmpe343.db.port", "3306")));
        return Optional.of(new DbConfig(host, port, dbName, user, pass, 5000));
    }

    /**
     * Ensures that a schema name is safe for disposable automated tests.
     *
     * @param schemaName schema name to verify
     * @throws IllegalArgumentException if the schema is blank, invalid, reserved or lacks the test prefix
     */
    public static void requireIsolatedTestSchemaName(String schemaName) {
        if (schemaName == null || schemaName.isBlank()) {
            throw new IllegalArgumentException("Isolated test schema name must be explicitly configured.");
        }
        String trimmed = schemaName.trim();
        String lower = trimmed.toLowerCase(Locale.ROOT);
        if (!trimmed.matches(SCHEMA_NAME_PATTERN)) {
            throw new IllegalArgumentException("Isolated test schema name contains invalid characters.");
        }
        if (FORBIDDEN_TEST_SCHEMAS.contains(lower)) {
            throw new IllegalArgumentException(
                    "Refusing to run disposable tests against protected schema: " + trimmed);
        }
        if (!lower.startsWith(ISOLATED_TEST_PREFIX)) {
            throw new IllegalArgumentException(
                    "Isolated test schema must start with '" + ISOLATED_TEST_PREFIX + "'.");
        }
    }

    /**
     * Builds the UTF-8, Europe/Istanbul JDBC URL for this configuration.
     *
     * @return JDBC connection URL
     */
    public String jdbcUrl() {
        return "jdbc:mysql://" + host + ":" + port + "/" + databaseName
                + "?useUnicode=true&characterEncoding=UTF-8"
                + "&connectionTimeZone=Europe/Istanbul"
                + "&connectTimeout=" + connectTimeoutMs;
    }

    /**
     * Returns the configured MySQL host name.
     *
     * @return MySQL host
     */
    public String host() {
        return host;
    }

    /**
     * Returns the configured MySQL TCP port.
     *
     * @return MySQL port
     */
    public int port() {
        return port;
    }

    /**
     * Returns the target database schema name.
     *
     * @return target schema name
     */
    public String databaseName() {
        return databaseName;
    }

    /**
     * Returns the configured MySQL user name.
     *
     * @return MySQL username
     */
    public String username() {
        return username;
    }

    /**
     * Returns the configured MySQL password for JDBC connection opening only.
     *
     * @return MySQL password (internal use only; never log)
     */
    public String password() {
        return password;
    }

    /**
     * Returns the JDBC connection timeout in milliseconds.
     *
     * @return connection timeout in milliseconds
     */
    public int connectTimeoutMs() {
        return connectTimeoutMs;
    }

    @Override
    public String toString() {
        return "DbConfig{host='" + host + "', port=" + port
                + ", databaseName='" + databaseName + "', username='" + username + "'}";
    }

    private static String resolve(String sysProp, String envVar, String fallback) {
        String prop = System.getProperty(sysProp);
        if (prop != null && !prop.isBlank()) {
            return prop.trim();
        }
        String env = System.getenv(envVar);
        if (env != null && !env.isBlank()) {
            return env.trim();
        }
        return fallback == null ? null : fallback.trim();
    }
}
