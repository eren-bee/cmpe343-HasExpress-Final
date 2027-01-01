package edu.khas.cmpe343.undo;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.List;
import java.util.Objects;
import java.util.Optional;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.locks.ReentrantLock;
import java.util.function.Consumer;
import java.util.function.Predicate;

/**
 * Per-user, per-session undo history backing both short-lived Undo toasts and the central
 * "Undo Last Operation" button.
 *
 * <p>Histories are strictly isolated by {@code ownerUserId}. Toast actions bind to their exact
 * {@link UndoableCommand#id()} so an expired or superseded toast cannot accidentally undo a
 * different operation. Cancelling a confirmation prompt leaves both state and history intact.</p>
 *
 * <p>Threading: the object monitor only guards the history and is held briefly, so
 * {@link #canUndo()} never waits for database work. A separate lock serializes undo executions,
 * and {@link UndoableCommand#undo()} and all listeners run outside the monitor.</p>
 *
 * <p>Undone, conflicting and unauthorized commands leave the history, so one command that can
 * never succeed does not block the older ones. Failed and cancelled commands stay for a retry.</p>
 */
public final class SessionUndoManager {

    /** Default maximum number of recent commands retained per session. */
    public static final int DEFAULT_MAX_HISTORY = 50;

    private final int ownerUserId;
    private final int maxHistory;
    private final Deque<UndoableCommand> stack = new ArrayDeque<>();
    private final List<Consumer<UndoEntry>> recordListeners = new CopyOnWriteArrayList<>();
    private final List<Runnable> historyChangeListeners = new CopyOnWriteArrayList<>();
    private final ReentrantLock undoLock = new ReentrantLock();
    private final VersionLedger versions = new VersionLedger();

    /** A compensating operation that is guarded by an optimistic {@code version} number. */
    @FunctionalInterface
    public interface VersionedUndo {

        /**
         * Reverses the action if the row still has the expected version.
         *
         * @param expectedVersion version the row must currently have
         * @return undo outcome
         * @throws Exception if the compensating operation fails
         */
        UndoResult undo(int expectedVersion) throws Exception;
    }

    /**
     * Creates an undo manager isolated to one user session.
     *
     * @param ownerUserId authenticated user ID, or {@code 0} for Guest mode
     */
    public SessionUndoManager(int ownerUserId) {
        this(ownerUserId, DEFAULT_MAX_HISTORY);
    }

    /**
     * Creates an undo manager with a custom history bound.
     *
     * @param ownerUserId authenticated user ID, or {@code 0} for Guest mode
     * @param maxHistory maximum commands retained (at least 1)
     */
    public SessionUndoManager(int ownerUserId, int maxHistory) {
        if (ownerUserId < 0) {
            throw new IllegalArgumentException("Owner user ID cannot be negative.");
        }
        if (maxHistory < 1) {
            throw new IllegalArgumentException("Max history must be at least 1.");
        }
        this.ownerUserId = ownerUserId;
        this.maxHistory = maxHistory;
    }

    /**
     * Returns the user ID that owns this undo history.
     *
     * @return owner user ID bound to this session history
     */
    public int ownerUserId() {
        return ownerUserId;
    }

    /**
     * Records a newly completed command and notifies toast/UI listeners.
     *
     * @param command completed undoable command belonging to this session owner
     */
    public void record(UndoableCommand command) {
        Objects.requireNonNull(command, "command");
        if (command.ownerUserId() != ownerUserId) {
            throw new SecurityException("Cannot record command for another user's undo history.");
        }
        synchronized (this) {
            stack.push(command);
            while (stack.size() > maxHistory) {
                stack.removeLast();
            }
        }
        UndoEntry entry = command.toEntry();
        for (Consumer<UndoEntry> listener : recordListeners) {
            listener.accept(entry);
        }
        notifyHistoryChanged();
    }

    /**
     * Returns metadata for the most recent undoable action, if any.
     *
     * @return latest undo entry or empty
     */
    public synchronized Optional<UndoEntry> previewLast() {
        UndoableCommand top = stack.peek();
        return top == null ? Optional.empty() : Optional.of(top.toEntry());
    }

    /**
     * Returns recent undo entries ordered from newest to oldest.
     *
     * @return immutable snapshot of recent undo entries
     */
    public synchronized List<UndoEntry> recentHistory() {
        List<UndoEntry> entries = new ArrayList<>(stack.size());
        for (UndoableCommand cmd : stack) {
            entries.add(cmd.toEntry());
        }
        return List.copyOf(entries);
    }

    /**
     * Checks whether at least one undoable action is recorded.
     *
     * @return true if there is at least one command in this session history
     */
    public synchronized boolean canUndo() {
        return !stack.isEmpty();
    }

    /**
     * Undoes the most recent action in LIFO order.
     *
     * @param confirmationPrompt invoked only when {@link UndoableCommand#requiresConfirmation()} is true;
     *                           returning {@code false} cancels without mutating state or history
     * @return structured undo result
     */
    public UndoResult undoLast(Predicate<UndoEntry> confirmationPrompt) {
        return runExclusively(null, confirmationPrompt, true);
    }

    /**
     * Undoes the command matching a specific toast's bound {@code commandId}.
     *
     * <p>To preserve safe reverse dependency order, a toast can only undo its bound command
     * while it remains the latest undoable command; otherwise a conflict result is returned
     * instructing the user to undo newer actions first.</p>
     *
     * @param commandId command ID bound to the clicked toast
     * @param confirmationPrompt confirmation callback for confirmation-gated actions
     * @return structured undo result
     */
    public UndoResult undoById(String commandId,
                               Predicate<UndoEntry> confirmationPrompt) {
        if (commandId == null || commandId.isBlank()) {
            return UndoResult.nothingToUndo();
        }
        return runExclusively(commandId, confirmationPrompt, true);
    }

    /**
     * Runs a version-guarded compensating operation, translating the version recorded by the
     * original action to the number the row has after newer actions were undone in this session.
     *
     * @param entityKey stable key of the guarded row, for example {@code "order:42"}
     * @param recordedVersion version of the row right after the original action
     * @param operation compensating operation receiving the expected version
     * @return outcome of the operation, or a failed result if it threw
     */
    public UndoResult undoVersioned(String entityKey, int recordedVersion, VersionedUndo operation) {
        Objects.requireNonNull(entityKey, "entityKey");
        Objects.requireNonNull(operation, "operation");
        int expected = versions.resolve(entityKey, recordedVersion);
        try {
            UndoResult result = operation.undo(expected);
            if (result == null) {
                return UndoResult.failed("undo.failed", "");
            }
            if (result.isUndone()) {
                versions.recordReversal(entityKey, recordedVersion, expected);
            }
            return result;
        } catch (Exception exception) {
            return UndoResult.failed("undo.failed", "");
        }
    }

    /**
     * Removes a command without undoing it, for actions already reversed on another screen.
     *
     * @param commandId command to drop from the history
     */
    public void discard(String commandId) {
        boolean removed;
        synchronized (this) {
            removed = stack.removeIf(command -> command.id().equals(commandId));
        }
        if (removed) {
            notifyHistoryChanged();
        }
    }

    /**
     * Tells whether a recorded command must be executed on the UI thread.
     *
     * @param commandId command ID to look up
     * @return the command's {@link UndoableCommand#runsOnUiThread()}, or false if not recorded
     */
    public synchronized boolean requiresUiThread(String commandId) {
        return stack.stream()
                .filter(command -> command.id().equals(commandId))
                .findFirst()
                .map(UndoableCommand::runsOnUiThread)
                .orElse(false);
    }

    /**
     * Clears all recorded commands on logout or session reset.
     */
    public void clear() {
        boolean changed;
        synchronized (this) {
            changed = !stack.isEmpty();
            stack.clear();
            versions.clear();
        }
        if (changed) {
            notifyHistoryChanged();
        }
    }

    /**
     * Detaches all listeners when a session ends so stale UI callbacks can never fire
     * for a subsequent user.
     */
    public void clearListeners() {
        recordListeners.clear();
        historyChangeListeners.clear();
    }

    /**
     * Registers a listener notified whenever a new undoable action is recorded (for Undo toasts).
     *
     * @param listener callback receiving the recorded entry
     */
    public void addRecordListener(Consumer<UndoEntry> listener) {
        recordListeners.add(Objects.requireNonNull(listener, "listener"));
    }

    /**
     * Unregisters a previously registered record listener.
     *
     * @param listener listener to remove
     */
    public void removeRecordListener(Consumer<UndoEntry> listener) {
        recordListeners.remove(listener);
    }

    /**
     * Registers a listener notified whenever history availability changes (for central Undo button).
     *
     * @param listener change callback
     */
    public void addHistoryChangeListener(Runnable listener) {
        historyChangeListeners.add(Objects.requireNonNull(listener, "listener"));
    }

    /**
     * Unregisters a previously registered history change listener.
     *
     * @param listener listener to remove
     */
    public void removeHistoryChangeListener(Runnable listener) {
        historyChangeListeners.remove(listener);
    }

    /**
     * Finds the entry that would be undone for a toast-bound {@code commandId}, or returns a
     * conflict/empty outcome without mutating the stack. Used to ask UI confirmation on the
     * JavaFX thread before dispatching JDBC undo work to a background thread.
     *
     * @param commandId optional command ID bound to a toast, or null for LIFO top command
     * @return target entry if eligible, or empty if nothing/conflict
     */
    public synchronized Optional<UndoEntry> resolveCandidate(String commandId) {
        if (stack.isEmpty()) {
            return Optional.empty();
        }
        UndoableCommand top = stack.peek();
        if (commandId == null || commandId.isBlank() || top.id().equals(commandId)) {
            return Optional.of(top.toEntry());
        }
        return Optional.empty();
    }

    /**
     * Executes the actual undo on the top command (intended to run off the JavaFX thread
     * AFTER confirmation has already been granted on the UI thread).
     *
     * @param expectedCommandId optional command ID bound to a toast, or null for LIFO top
     * @return structured undo result
     */
    public UndoResult executeConfirmedUndo(String expectedCommandId) {
        return runExclusively(expectedCommandId, null, false);
    }

    private UndoResult runExclusively(String expectedCommandId,
                                      Predicate<UndoEntry> confirmationPrompt,
                                      boolean askConfirmation) {
        boolean removed = false;
        UndoResult result;
        undoLock.lock();
        try {
            UndoableCommand command;
            // The top is read only after the undo lock is held, so a waiting request
            // never re-runs a command that the previous one already removed.
            synchronized (this) {
                command = stack.peek();
                if (command == null) {
                    return UndoResult.nothingToUndo();
                }
                if (expectedCommandId != null && !expectedCommandId.isBlank()
                        && !command.id().equals(expectedCommandId)) {
                    if (stack.stream().anyMatch(cmd -> cmd.id().equals(expectedCommandId))) {
                        return UndoResult.conflict(
                                "undo.conflict.newer_action");
                    }
                    return UndoResult.nothingToUndo();
                }
            }
            if (askConfirmation && command.requiresConfirmation()
                    && (confirmationPrompt == null || !confirmationPrompt.test(command.toEntry()))) {
                return UndoResult.cancelled();
            }
            result = command.undo();
            if (result == null) {
                return UndoResult.failed("undo.failed", "");
            }
            if (isTerminal(result.status())) {
                // Remove this exact command: the history may have changed while it was running.
                UndoableCommand executed = command;
                synchronized (this) {
                    removed = stack.removeIf(cmd -> cmd == executed);
                }
            }
        } finally {
            undoLock.unlock();
        }
        if (removed) {
            notifyHistoryChanged();
        }
        return result;
    }

    private static boolean isTerminal(UndoResult.Status status) {
        return status == UndoResult.Status.UNDONE
                || status == UndoResult.Status.CONFLICT
                || status == UndoResult.Status.UNAUTHORIZED;
    }

    private void notifyHistoryChanged() {
        for (Runnable listener : historyChangeListeners) {
            listener.run();
        }
    }
}
