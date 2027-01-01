package edu.khas.cmpe343.config;

import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.SQLException;
import java.util.Objects;

/**
 * Opens MySQL JDBC connections using an immutable {@link DbConfig}.
 */
public final class JdbcConnectionProvider implements ConnectionProvider {

    private final DbConfig config;

    /**
     * Creates a connection provider for the supplied database configuration.
     *
     * @param config immutable MySQL connection settings
     */
    public JdbcConnectionProvider(DbConfig config) {
        this.config = Objects.requireNonNull(config, "config");
    }

    /**
     * Returns the underlying configuration (without exposing credentials in logs).
     *
     * @return database configuration
     */
    public DbConfig config() {
        return config;
    }

    @Override
    public Connection open() throws SQLException {
        return DriverManager.getConnection(config.jdbcUrl(), config.username(), config.password());
    }
}
