package edu.khas.cmpe343.undo;

import java.time.Instant;
import java.util.Arrays;
import java.util.Objects;

/**
 * Display metadata for a recorded undoable action shown in Undo toasts and recent history.
 *
 * @param id unique command identifier
 * @param ownerUserId acting user ID (0 for Guest UI-only actions)
 * @param descriptionKey localization key for UI presentation
 * @param descriptionArgs non-sensitive formatting arguments
 * @param executedAt original execution instant
 * @param requiresConfirmation whether confirmation must be requested before undo
 */
public record UndoEntry(
        String id,
        int ownerUserId,
        String descriptionKey,
        Object[] descriptionArgs,
        Instant executedAt,
        boolean requiresConfirmation
) {
    /** Copies {@code descriptionArgs} defensively. */
    public UndoEntry {
        Objects.requireNonNull(id, "id");
        Objects.requireNonNull(descriptionKey, "descriptionKey");
        Objects.requireNonNull(executedAt, "executedAt");
        descriptionArgs = descriptionArgs == null
                ? new Object[0]
                : Arrays.copyOf(descriptionArgs, descriptionArgs.length);
    }

    /**
     * Returns a defensive copy of formatting arguments.
     *
     * @return formatting arguments copy
     */
    @Override
    public Object[] descriptionArgs() {
        return Arrays.copyOf(descriptionArgs, descriptionArgs.length);
    }
}
