package edu.khas.cmpe343.config;

import java.sql.Connection;
import java.sql.SQLException;

/**
 * Abstraction for opening JDBC connections without coupling services to {@link java.sql.DriverManager}.
 */
@FunctionalInterface
public interface ConnectionProvider {

    /**
     * Opens a new JDBC connection that the caller is responsible for closing.
     *
     * @return an open database connection
     * @throws SQLException if the connection cannot be established
     */
    Connection open() throws SQLException;
}
