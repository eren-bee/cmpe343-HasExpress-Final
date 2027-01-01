package edu.khas.cmpe343.config;

import edu.khas.cmpe343.db.IsolatedSchemaFixture;
import edu.khas.cmpe343.ui.AsyncTaskRunner;
import org.junit.jupiter.api.Test;

import java.io.IOException;
import java.lang.reflect.Proxy;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.Connection;
import java.sql.SQLException;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * Verifies isolated schema safety checks, JDBC transaction rollback behavior,
 * fresh final schema DDL invariants and stale-async cancellation.
 */
class ConfigSchemaAndTransactionTest {

    @Test
    void blocksProtectedSchemasAndHidesPasswordsInToString() {
        assertThrows(IllegalArgumentException.class, () -> DbConfig.requireIsolatedTestSchemaName("cmpe343"));
        assertThrows(IllegalArgumentException.class, () -> DbConfig.requireIsolatedTestSchemaName("CMPE343"));
        assertThrows(IllegalArgumentException.class, () -> DbConfig.requireIsolatedTestSchemaName("mysql"));
        assertThrows(IllegalArgumentException.class, () -> DbConfig.requireIsolatedTestSchemaName("other_db"));
        assertThrows(IllegalArgumentException.class, () -> DbConfig.requireIsolatedTestSchemaName(" "));

        DbConfig testConfig = DbConfig.forIsolatedTest(
                "localhost", 3306, "cmpe343_test_phase1", "test_user", "super-secret-value");
        assertTrue(testConfig.jdbcUrl().contains("characterEncoding=UTF-8"));
        assertTrue(testConfig.jdbcUrl().contains("Europe/Istanbul"));
        assertFalse(testConfig.toString().contains("super-secret-value"));
    }

    @Test
    void rollsBackTransactionOnFailureAndCommitsOnSuccess() throws SQLException {
        AtomicBoolean committed = new AtomicBoolean(false);
        AtomicBoolean rolledBack = new AtomicBoolean(false);
        AtomicBoolean autoCommit = new AtomicBoolean(true);

        ConnectionProvider stubProvider = () -> (Connection) Proxy.newProxyInstance(
                Connection.class.getClassLoader(),
                new Class<?>[]{Connection.class},
                (proxy, method, args) -> switch (method.getName()) {
                    case "getAutoCommit" -> autoCommit.get();
                    case "setAutoCommit" -> {
                        autoCommit.set((Boolean) args[0]);
                        yield null;
                    }
                    case "commit" -> {
                        committed.set(true);
                        yield null;
                    }
                    case "rollback" -> {
                        rolledBack.set(true);
                        yield null;
                    }
                    case "isClosed" -> false;
                    case "close" -> null;
                    default -> throw new UnsupportedOperationException(method.getName());
                });

        TransactionManager tx = new TransactionManager(stubProvider);
        String ok = tx.inTransaction(conn -> "done");
        assertEquals("done", ok);
        assertTrue(committed.get());
        assertFalse(rolledBack.get());
        assertTrue(autoCommit.get());

        committed.set(false);
        rolledBack.set(false);
        assertThrows(IllegalStateException.class, () -> tx.inTransaction(conn -> {
            throw new IllegalStateException("boom");
        }));
        assertFalse(committed.get());
        assertTrue(rolledBack.get());
        assertTrue(autoCommit.get());
    }

    @Test
    void rollsBackOnJvmErrorAndCommitFailureAndNeverRestoresAutoCommitWhenRollbackFails() {
        // 1. JVM Error (AssertionError) must trigger rollback and propagate Error
        AtomicBoolean rolledBackOnError = new AtomicBoolean(false);
        AtomicBoolean closedOnError = new AtomicBoolean(false);
        TransactionManager errorTx = new TransactionManager(() -> stubConnection(
                false, false, rolledBackOnError, new AtomicBoolean(), closedOnError));

        assertThrows(AssertionError.class, () -> errorTx.inTransaction(conn -> {
            throw new AssertionError("fatal-check");
        }));
        assertTrue(rolledBackOnError.get(), "Rollback must run on Error");
        assertTrue(closedOnError.get(), "Connection must close on Error");

        // 2. Commit failure must trigger rollback and rethrow original SQLException
        AtomicBoolean rolledBackOnCommit = new AtomicBoolean(false);
        AtomicBoolean closedOnCommit = new AtomicBoolean(false);
        TransactionManager commitFailTx = new TransactionManager(() -> stubConnection(
                true, false, rolledBackOnCommit, new AtomicBoolean(), closedOnCommit));

        SQLException commitEx = assertThrows(SQLException.class,
                () -> commitFailTx.inTransaction(conn -> "ok"));
        assertEquals("commit-failed", commitEx.getMessage());
        assertTrue(rolledBackOnCommit.get(), "Rollback must run when commit fails");
        assertTrue(closedOnCommit.get());

        // 3. Rollback failure must NEVER call setAutoCommit(true), must close connection,
        //    and must preserve both original failure and suppressed rollback exception
        AtomicBoolean setAutoCommitTrueCalled = new AtomicBoolean(false);
        AtomicBoolean closedOnRollbackFail = new AtomicBoolean(false);
        TransactionManager rollbackFailTx = new TransactionManager(() -> stubConnection(
                false, true, new AtomicBoolean(), setAutoCommitTrueCalled, closedOnRollbackFail));

        SQLException original = assertThrows(SQLException.class, () -> rollbackFailTx.inTransaction(conn -> {
            throw new SQLException("work-failed");
        }));
        assertEquals("work-failed", original.getMessage());
        assertFalse(setAutoCommitTrueCalled.get(),
                "setAutoCommit(true) must NEVER be called after a failed rollback");
        assertTrue(closedOnRollbackFail.get(), "Tainted connection must be closed");
        assertEquals(1, original.getSuppressed().length, "Rollback failure must be preserved as suppressed");
        assertEquals("rollback-failed", original.getSuppressed()[0].getMessage());
    }

    private static Connection stubConnection(boolean failCommit,
                                             boolean failRollback,
                                             AtomicBoolean rolledBack,
                                             AtomicBoolean setAutoCommitTrueCalled,
                                             AtomicBoolean closed) {
        AtomicBoolean autoCommit = new AtomicBoolean(true);
        return (Connection) Proxy.newProxyInstance(
                Connection.class.getClassLoader(),
                new Class<?>[]{Connection.class},
                (proxy, method, args) -> switch (method.getName()) {
                    case "getAutoCommit" -> autoCommit.get();
                    case "setAutoCommit" -> {
                        boolean next = (Boolean) args[0];
                        if (next) {
                            setAutoCommitTrueCalled.set(true);
                        }
                        autoCommit.set(next);
                        yield null;
                    }
                    case "commit" -> {
                        if (failCommit) {
                            throw new SQLException("commit-failed");
                        }
                        yield null;
                    }
                    case "rollback" -> {
                        if (failRollback) {
                            throw new SQLException("rollback-failed");
                        }
                        rolledBack.set(true);
                        yield null;
                    }
                    case "isClosed" -> closed.get();
                    case "close" -> {
                        closed.set(true);
                        yield null;
                    }
                    default -> throw new UnsupportedOperationException(method.getName());
                });
    }

    @Test
    void validatesFreshFinalSchemaDdlContract() throws IOException {
        Path schemaPath = Path.of("database", "schema_final.sql");
        assertTrue(Files.isRegularFile(schemaPath), "database/schema_final.sql must exist");
        String sql = Files.readString(schemaPath, StandardCharsets.UTF_8);

        List<String> statements = IsolatedSchemaFixture.splitSqlStatements(sql);
        String executableSql = String.join("\n", statements);
        String upperExecutable = executableSql.toUpperCase(java.util.Locale.ROOT);

        assertFalse(upperExecutable.contains("USE CMPE343"));
        assertFalse(upperExecutable.contains("CREATE DATABASE"));
        assertFalse(upperExecutable.contains("DROP DATABASE"));
        assertFalse(upperExecutable.contains("GRANT "));
        assertFalse(executableSql.contains("'COD'"));
        assertTrue(upperExecutable.contains("LONGBLOB"));
        assertTrue(upperExecutable.contains("LONGTEXT"));

        long createTables = statements.stream()
                .filter(s -> s.toUpperCase(java.util.Locale.ROOT).startsWith("CREATE TABLE"))
                .count();
        assertEquals(17L, createTables, "Fresh final schema must declare all 17 tables");
    }

    @Test
    void discardsStaleAsyncResults() throws InterruptedException {
        try (AsyncTaskRunner runner = new AsyncTaskRunner(Runnable::run)) {
            CountDownLatch firstStarted = new CountDownLatch(1);
            CountDownLatch releaseFirst = new CountDownLatch(1);
            CountDownLatch secondDone = new CountDownLatch(1);
            AtomicReference<String> delivered = new AtomicReference<>();

            runner.runLatest(() -> {
                firstStarted.countDown();
                releaseFirst.await(2, TimeUnit.SECONDS);
                return "stale";
            }, delivered::set, err -> {});

            assertTrue(firstStarted.await(2, TimeUnit.SECONDS));

            runner.runLatest(() -> "fresh", value -> {
                delivered.set(value);
                secondDone.countDown();
            }, err -> {});

            assertTrue(secondDone.await(2, TimeUnit.SECONDS));
            releaseFirst.countDown();
            Thread.sleep(60);
            assertEquals("fresh", delivered.get());
        }
    }
}
