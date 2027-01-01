package edu.khas.cmpe343.config;

import java.sql.Connection;
import java.sql.SQLException;
import java.sql.SQLIntegrityConstraintViolationException;
import java.util.Objects;

/**
 * Coordinates single-connection JDBC transactions shared across participating DAOs.
 *
 * <p>Every multi-step business write executes inside one transaction; any {@link SQLException}
 * or {@link RuntimeException} triggers a full rollback with suppressed rollback error tracking.</p>
 */
public final class TransactionManager {

    /**
     * Unit of SQL work that returns a value.
     *
     * @param <T> result type
     */
    @FunctionalInterface
    public interface SqlWork<T> {
        /**
         * Executes database work on the shared connection.
         *
         * @param connection active JDBC connection
         * @return operation result
         * @throws SQLException if any database statement fails
         */
        T run(Connection connection) throws SQLException;
    }

    /**
     * Unit of SQL work that returns no value.
     */
    @FunctionalInterface
    public interface VoidSqlWork {
        /**
         * Executes database work on the shared connection.
         *
         * @param connection active JDBC connection
         * @throws SQLException if any database statement fails
         */
        void run(Connection connection) throws SQLException;
    }

    private final ConnectionProvider provider;

    /**
     * Creates a transaction manager backed by the given connection provider.
     *
     * @param provider JDBC connection factory
     */
    public TransactionManager(ConnectionProvider provider) {
        this.provider = Objects.requireNonNull(provider, "provider");
    }

    /**
     * Executes read-only database work on a single auto-managed connection.
     *
     * @param work read operation
     * @param <T> result type
     * @return result returned by {@code work}
     * @throws SQLException if a database error occurs
     */
    public <T> T readOnly(SqlWork<T> work) throws SQLException {
        Objects.requireNonNull(work, "work");
        try (Connection connection = provider.open()) {
            return work.run(connection);
        }
    }

    /**
     * Executes database work inside a single atomic transaction.
     *
     * <p>Any {@link SQLException}, {@link RuntimeException} or {@link Error} thrown by
     * {@code work} or {@link Connection#commit()} triggers a rollback. If rollback itself
     * fails, {@code autoCommit} is intentionally NOT restored (preventing implicit commits
     * on MySQL JDBC) and the tainted connection is closed directly while preserving both
     * the original failure and suppressed rollback/close errors.</p>
     *
     * @param work transactional business work
     * @param <T> result type
     * @return value returned by {@code work} after commit
     * @throws SQLException if the work or commit fails
     */
    public <T> T inTransaction(SqlWork<T> work) throws SQLException {
        Objects.requireNonNull(work, "work");
        Connection connection = provider.open();
        boolean previousAutoCommit = true;
        boolean autoCommitChanged = false;
        boolean rollbackFailed = false;
        Throwable failure = null;

        try {
            previousAutoCommit = connection.getAutoCommit();
            connection.setAutoCommit(false);
            autoCommitChanged = true;

            T result = work.run(connection);
            connection.commit();
            return result;
        } catch (Throwable error) {
            failure = error;
            try {
                connection.rollback();
            } catch (Throwable rollbackError) {
                rollbackFailed = true;
                error.addSuppressed(rollbackError);
            }
            if (error instanceof SQLException sqlException) {
                throw sqlException;
            }
            if (error instanceof RuntimeException runtimeException) {
                throw runtimeException;
            }
            if (error instanceof Error jvmError) {
                throw jvmError;
            }
            throw new IllegalStateException("Unexpected transaction failure.", error);
        } finally {
            if (autoCommitChanged && !rollbackFailed) {
                restoreAutoCommitQuietly(connection, previousAutoCommit, failure);
            }
            closeQuietly(connection, failure);
        }
    }

    /**
     * Executes void database work inside a single atomic transaction.
     *
     * @param work transactional business work
     * @throws SQLException if the work or commit fails
     */
    public void inTransactionVoid(VoidSqlWork work) throws SQLException {
        Objects.requireNonNull(work, "work");
        inTransaction(connection -> {
            work.run(connection);
            return null;
        });
    }

    /**
     * Identifies duplicate key or integrity constraint violations across MySQL error codes.
     *
     * @param exception SQL exception to inspect
     * @return true if the exception indicates a uniqueness or integrity constraint violation
     */
    public static boolean isConstraintViolation(SQLException exception) {
        return exception instanceof SQLIntegrityConstraintViolationException
                || exception.getErrorCode() == 1062
                || exception.getErrorCode() == 1451
                || exception.getErrorCode() == 1452
                || "23000".equals(exception.getSQLState());
    }

    private static void restoreAutoCommitQuietly(Connection connection,
                                                 boolean previousAutoCommit,
                                                 Throwable failure) {
        try {
            if (!connection.isClosed()) {
                connection.setAutoCommit(previousAutoCommit);
            }
        } catch (Throwable restoreError) {
            if (failure != null) {
                failure.addSuppressed(restoreError);
            }
        }
    }

    private static void closeQuietly(Connection connection, Throwable failure) {
        try {
            connection.close();
        } catch (Throwable closeError) {
            if (failure != null) {
                failure.addSuppressed(closeError);
            }
        }
    }
}
