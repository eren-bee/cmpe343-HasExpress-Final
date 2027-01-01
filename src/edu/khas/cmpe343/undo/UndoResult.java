package edu.khas.cmpe343.undo;

import java.util.Objects;

/**
 * Outcome of attempting to undo a recorded command.
 *
 * @param status categorical outcome
 * @param messageKey localization key explaining the outcome
 * @param detail optional non-sensitive contextual detail
 */
public record UndoResult(Status status, String messageKey, String detail) {

    /** Possible results of an undo attempt. */
    public enum Status {
        /** The compensating action succeeded and state was restored. */
        UNDONE,
        /** Reversal was blocked to avoid overwriting conflicting later state. */
        CONFLICT,
        /** The acting user is no longer authorized or is banned. */
        UNAUTHORIZED,
        /** No matching undoable action exists in the session history. */
        NOTHING_TO_UNDO,
        /** The user declined the confirmation prompt; state and history remain intact. */
        CANCELLED,
        /** An unexpected technical error prevented reversal. */
        FAILED
    }

    /** Validates non-null status and message key. */
    public UndoResult {
        Objects.requireNonNull(status, "status");
        Objects.requireNonNull(messageKey, "messageKey");
        detail = detail == null ? "" : detail;
    }

    /**
     * Indicates whether the undo operation succeeded.
     *
     * @return true when the command was successfully undone
     */
    public boolean isUndone() {
        return status == Status.UNDONE;
    }

    /**
     * Creates a successful undo result.
     *
     * @param messageKey localization key
     * @return UNDONE result
     */
    public static UndoResult undone(String messageKey) {
        return new UndoResult(Status.UNDONE, messageKey, "");
    }

    /**
     * Creates a conflict result without mutating state.
     *
     * @param messageKey localization key
     * @param detail non-sensitive conflict explanation
     * @return CONFLICT result
     */
    public static UndoResult conflict(String messageKey, String detail) {
        return new UndoResult(Status.CONFLICT, messageKey, detail);
    }

    /**
     * Creates an unauthorized result.
     *
     * @param messageKey localization key
     * @return UNAUTHORIZED result
     */
    public static UndoResult unauthorized(String messageKey) {
        return new UndoResult(Status.UNAUTHORIZED, messageKey, "");
    }

    /**
     * Creates a nothing-to-undo result.
     *
     * @return NOTHING_TO_UNDO result
     */
    public static UndoResult nothingToUndo() {
        return new UndoResult(Status.NOTHING_TO_UNDO, "undo.empty", "");
    }

    /**
     * Creates a cancelled result when the user declines confirmation.
     *
     * @return CANCELLED result
     */
    public static UndoResult cancelled() {
        return new UndoResult(Status.CANCELLED, "undo.cancelled", "");
    }

    /**
     * Creates a technical failure result.
     *
     * @param messageKey localization key
     * @param detail safe error summary
     * @return FAILED result
     */
    public static UndoResult failed(String messageKey, String detail) {
        return new UndoResult(Status.FAILED, messageKey, detail);
    }

    /**
     * Creates a localized conflict without extra details.
     * @param messageKey resource bundle key
     * @return a conflict that leaves the undo stack unchanged
     */
    public static UndoResult conflict(String messageKey) {
        return conflict(messageKey, "");
    }
}
