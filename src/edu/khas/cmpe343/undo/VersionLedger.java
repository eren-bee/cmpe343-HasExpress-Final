package edu.khas.cmpe343.undo;

import java.util.HashMap;
import java.util.Map;

/**
 * Remembers, for one session, which version numbers stand for the same row content after undos.
 *
 * <p>An undo restores old content but still increases the row version. Example: an order starts
 * at version 0, "claim" makes it 1 and "advance" makes it 2. Undoing "advance" restores the
 * content of version 1, but the row is now numbered 3. The ledger stores {@code 1 -> 3}, so
 * undoing "claim" (recorded at version 1) expects version 3. After that the row is numbered 4
 * with the content of version 0, and {@code 0 -> 4} is stored.</p>
 *
 * <p>A change made outside this undo history increases the real version without adding a mapping,
 * so the undo still ends in a conflict.</p>
 */
final class VersionLedger {

    private final Map<String, Map<Integer, Integer>> aliases = new HashMap<>();

    /**
     * Follows the mappings to the number that currently stands for the given version.
     *
     * @param entityKey row key
     * @param version version recorded by the original action
     * @return version the row is expected to have now
     */
    synchronized int resolve(String entityKey, int version) {
        Map<Integer, Integer> rowAliases = aliases.getOrDefault(entityKey, Map.of());
        int current = version;
        // Mapped values are always larger than their keys, so this cannot loop forever.
        for (Integer next = rowAliases.get(current); next != null; next = rowAliases.get(current)) {
            current = next;
        }
        return current;
    }

    /**
     * Stores the effect of a successful undo of the action that changed {@code v-1} into {@code v}.
     *
     * @param entityKey row key
     * @param recordedVersion version {@code v} recorded by the original action
     * @param revertedAtVersion row version on which the undo was applied
     */
    synchronized void recordReversal(String entityKey, int recordedVersion, int revertedAtVersion) {
        if (recordedVersion <= 0) {
            return;
        }
        aliases.computeIfAbsent(entityKey, key -> new HashMap<>())
                .put(recordedVersion - 1, revertedAtVersion + 1);
    }

    /** Forgets all mappings. */
    synchronized void clear() {
        aliases.clear();
    }
}
