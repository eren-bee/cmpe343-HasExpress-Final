package edu.khas.cmpe343.config;

import java.time.Clock;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.YearMonth;
import java.time.ZoneId;
import java.util.Objects;

/**
 * Injectable application clock anchored to {@code Europe/Istanbul} by default.
 *
 * <p>Services use this wrapper instead of static {@code LocalDateTime.now()} calls so
 * scheduled campaign boundaries, card expiry checks and timestamps remain deterministic
 * and testable.</p>
 */
public final class AppClock {

    /** Canonical time zone used across pricing campaigns, invoices and expiry checks. */
    public static final ZoneId DEFAULT_ZONE = ZoneId.of("Europe/Istanbul");

    private final Clock clock;

    /**
     * Creates a clock using the system clock in {@link #DEFAULT_ZONE}.
     */
    public AppClock() {
        this(Clock.system(DEFAULT_ZONE));
    }

    /**
     * Creates a clock backed by the supplied {@link Clock}.
     *
     * @param clock time source to use
     */
    public AppClock(Clock clock) {
        this.clock = Objects.requireNonNull(clock, "clock");
    }

    /**
     * Creates a fixed clock in {@link #DEFAULT_ZONE} for deterministic boundary tests.
     *
     * @param localDateTime fixed Istanbul date and time
     * @return fixed application clock
     */
    public static AppClock fixedAt(LocalDateTime localDateTime) {
        Objects.requireNonNull(localDateTime, "localDateTime");
        Instant instant = localDateTime.atZone(DEFAULT_ZONE).toInstant();
        return new AppClock(Clock.fixed(instant, DEFAULT_ZONE));
    }

    /**
     * Returns the underlying Java {@link Clock}.
     *
     * @return underlying clock
     */
    public Clock clock() {
        return clock;
    }

    /**
     * Returns the time zone associated with this clock.
     *
     * @return configured zone ID
     */
    public ZoneId zone() {
        return clock.getZone();
    }

    /**
     * Returns the current instant.
     *
     * @return current instant
     */
    public Instant nowInstant() {
        return clock.instant();
    }

    /**
     * Returns the current local date and time in this clock's zone.
     *
     * @return current local date-time
     */
    public LocalDateTime nowDateTime() {
        return LocalDateTime.now(clock);
    }

    /**
     * Returns the current local date in this clock's zone.
     *
     * @return current local date
     */
    public LocalDate today() {
        return LocalDate.now(clock);
    }

    /**
     * Returns the current year and month in this clock's zone.
     *
     * @return current year-month
     */
    public YearMonth currentYearMonth() {
        return YearMonth.now(clock);
    }
}
