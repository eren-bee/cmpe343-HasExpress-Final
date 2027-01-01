package edu.khas.cmpe343.undo;

import java.time.Instant;
import java.util.Objects;

/**
 * Contract for any user-visible or persistent action that can be undone in a session.
 *
 * <p>Implementations that reverse persisted database changes MUST open a new compensating
 * transaction inside {@link #undo()}, verify ownership, role, ban status and entity versions,
 * and return {@link UndoResult#conflict(String, String)} rather than blindly overwriting
 * newer changes.</p>
 */
public interface UndoableCommand {

    /**
     * Unique per-command identifier used to bind short-lived Undo toasts to their exact action.
     *
     * @return non-blank command ID
     */
    String id();

    /**
     * Owner user ID for session isolation, or {@code 0} for Guest UI-only actions.
     *
     * @return acting user ID
     */
    int ownerUserId();

    /**
     * Localization key describing the action in toasts and the Undo Last Operation list.
     *
     * @return i18n resource key
     */
    String descriptionKey();

    /**
     * Optional non-sensitive formatting arguments for {@link #descriptionKey()}.
     *
     * @return formatting arguments (never containing passwords, hashes, full card numbers or CVV)
     */
    default Object[] descriptionArgs() {
        return new Object[0];
    }

    /**
     * Timestamp when the original action succeeded.
     *
     * @return execution timestamp
     */
    Instant executedAt();

    /**
     * Indicates whether the UI must ask explicit confirmation before reversing this command
     * (required for account setting reversals).
     *
     * @return true if confirmation is required before undo
     */
    default boolean requiresConfirmation() {
        return false;
    }

    /**
     * Indicates whether {@link #undo()} must run on the UI thread. Only commands that change
     * interface state alone, such as language or theme, return true.
     *
     * @return true if the undo must not be dispatched to a background thread
     */
    default boolean runsOnUiThread() {
        return false;
    }

    /**
     * Reverses the action using a new compensating transaction or UI state restore.
     *
     * @return structured undo outcome
     */
    UndoResult undo();

    /**
     * Creates a display-safe immutable snapshot for UI lists and toasts.
     *
     * @return undo entry metadata
     */
    default UndoEntry toEntry() {
        return new UndoEntry(
                Objects.requireNonNull(id(), "id"),
                ownerUserId(),
                Objects.requireNonNull(descriptionKey(), "descriptionKey"),
                descriptionArgs(),
                Objects.requireNonNull(executedAt(), "executedAt"),
                requiresConfirmation()
        );
    }
}
