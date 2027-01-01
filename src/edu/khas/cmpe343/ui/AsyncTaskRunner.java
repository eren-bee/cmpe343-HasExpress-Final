package edu.khas.cmpe343.ui;

import java.util.Objects;
import java.util.concurrent.Callable;
import java.util.concurrent.Executor;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicLong;
import java.util.function.Consumer;
import java.util.function.LongSupplier;

/**
 * Runs blocking JDBC, PDF I/O and game search work off the JavaFX Application Thread,
 * guarding against stale async responses and duplicate submissions.
 */
public final class AsyncTaskRunner implements AutoCloseable {

    private final ExecutorService workerPool;
    private final Executor uiDispatcher;
    private final AtomicLong latestToken = new AtomicLong(0L);

    /**
     * Creates a task runner with a custom UI thread dispatcher (for example
     * {@code javafx.application.Platform::runLater} or an inline executor in unit tests).
     *
     * @param uiDispatcher executor delivering results back onto the UI thread
     */
    public AsyncTaskRunner(Executor uiDispatcher) {
        this.uiDispatcher = Objects.requireNonNull(uiDispatcher, "uiDispatcher");
        this.workerPool = Executors.newFixedThreadPool(2, runnable -> {
            Thread thread = new Thread(runnable, "hasexpress-worker");
            thread.setDaemon(true);
            return thread;
        });
    }

    /**
     * Submits a background task using latest-wins staleness protection.
     * If a newer task is submitted before this one completes, its UI callback is discarded.
     *
     * @param task background computation
     * @param onSuccess callback delivered on the UI dispatcher when still current
     * @param onError error callback delivered on the UI dispatcher when still current
     * @param <T> result type
     */
    public <T> void runLatest(Callable<T> task,
                              Consumer<T> onSuccess,
                              Consumer<Throwable> onError) {
        Objects.requireNonNull(task, "task");
        Objects.requireNonNull(onSuccess, "onSuccess");
        Objects.requireNonNull(onError, "onError");
        long token = latestToken.incrementAndGet();
        workerPool.submit(() -> {
            try {
                T result = task.call();
                if (latestToken.get() == token) {
                    uiDispatcher.execute(() -> {
                        if (latestToken.get() == token) {
                            onSuccess.accept(result);
                        }
                    });
                }
            } catch (Throwable error) {
                if (latestToken.get() == token) {
                    uiDispatcher.execute(() -> {
                        if (latestToken.get() == token) {
                            onError.accept(error);
                        }
                    });
                }
            }
        });
    }

    /**
     * Submits an independent background task (such as checkout or PDF generation) whose result
     * must always be delivered to the UI thread.
     *
     * @param task background computation
     * @param onSuccess callback delivered on the UI dispatcher
     * @param onError error callback delivered on the UI dispatcher
     * @param <T> result type
     */
    public <T> void run(Callable<T> task,
                        Consumer<T> onSuccess,
                        Consumer<Throwable> onError) {
        Objects.requireNonNull(task, "task");
        Objects.requireNonNull(onSuccess, "onSuccess");
        Objects.requireNonNull(onError, "onError");
        workerPool.submit(() -> {
            try {
                T result = task.call();
                uiDispatcher.execute(() -> onSuccess.accept(result));
            } catch (Throwable error) {
                uiDispatcher.execute(() -> onError.accept(error));
            }
        });
    }

    /**
     * Invalidates any pending {@link #runLatest} tasks so delayed callbacks are discarded
     * (for example on logout or session switch).
     */
    public void invalidatePending() {
        latestToken.incrementAndGet();
    }

    /**
     * Submits a background task bound to a specific session generation so delayed results
     * arriving after logout or user switch are silently discarded.
     *
     * @param expectedGeneration session generation captured when the request started
     * @param currentGeneration supplier returning the current session generation
     * @param task background computation
     * @param onSuccess callback delivered on UI dispatcher only if generation still matches
     * @param onError error callback delivered on UI dispatcher only if generation still matches
     * @param <T> result type
     */
    public <T> void runForSession(long expectedGeneration,
                                  LongSupplier currentGeneration,
                                  Callable<T> task,
                                  Consumer<T> onSuccess,
                                  Consumer<Throwable> onError) {
        Objects.requireNonNull(currentGeneration, "currentGeneration");
        Objects.requireNonNull(task, "task");
        Objects.requireNonNull(onSuccess, "onSuccess");
        Objects.requireNonNull(onError, "onError");
        workerPool.submit(() -> {
            try {
                T result = task.call();
                if (currentGeneration.getAsLong() == expectedGeneration) {
                    uiDispatcher.execute(() -> {
                        if (currentGeneration.getAsLong() == expectedGeneration) {
                            onSuccess.accept(result);
                        }
                    });
                }
            } catch (Throwable error) {
                if (currentGeneration.getAsLong() == expectedGeneration) {
                    uiDispatcher.execute(() -> {
                        if (currentGeneration.getAsLong() == expectedGeneration) {
                            onError.accept(error);
                        }
                    });
                }
            }
        });
    }

    @Override
    public void close() {
        workerPool.shutdownNow();
    }
}
