package edu.khas.cmpe343.admin;

import edu.khas.cmpe343.account.AuthorizationException;
import edu.khas.cmpe343.account.AuthorizationGuard;
import edu.khas.cmpe343.account.InputValidator;
import edu.khas.cmpe343.account.Role;
import edu.khas.cmpe343.checkout.Coupon;
import edu.khas.cmpe343.checkout.PricingService;
import edu.khas.cmpe343.config.TransactionManager;
import edu.khas.cmpe343.product.Product;
import edu.khas.cmpe343.account.PasswordUtil;
import edu.khas.cmpe343.undo.UndoResult;

import java.math.BigDecimal;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Statement;
import java.sql.Timestamp;
import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.Optional;

/**
 * Administrative operations service covering seller application review, carrier account
 * provisioning, user/product listings, complaint moderation, user ban/unban, and scheduled
 * promotional campaign management with audit logging and compensating Undo.
 */
public class AdminOperationsService {

    /**
     * Summary row for user listings and pending seller reviews.
     *
     * @param id user ID
     * @param username login username
     * @param fullName user full name
     * @param email email address
     * @param role current role
     * @param sellerStatus seller application status
     * @param storeName store name
     * @param banned whether banned
     * @param version optimistic lock version
     */
    public record AdminUserRow(
            int id,
            String username,
            String fullName,
            String email,
            Role role,
            String sellerStatus,
            String storeName,
            boolean banned,
            int version
    ) {
    }

    /**
     * Summary row for admin product oversight.
     *
     * @param id product ID
     * @param sellerName seller name or store
     * @param name product name
     * @param category product category
     * @param basePrice base price
     * @param stock stock quantity
     * @param active active flag
     */
    public record AdminProductRow(
            int id,
            String sellerName,
            String name,
            Product.Category category,
            BigDecimal basePrice,
            int stock,
            boolean active
    ) {
    }

    /**
     * Customer-submitted user complaint row.
     *
     * @param id report ID
     * @param reporterId reporter user ID
     * @param reporterName reporter full name
     * @param reportedUserId reported user ID
     * @param reportedName reported full name
     * @param reason complaint reason
     * @param status report status
     * @param adminNote optional admin resolution note
     * @param version optimistic lock version
     */
    public record UserReportRow(
            int id,
            int reporterId,
            String reporterName,
            int reportedUserId,
            String reportedName,
            String reason,
            String status,
            String adminNote,
            int version
    ) {
    }

    /**
     * Admin campaign row including optimistic version.
     *
     * @param campaign scheduled campaign view
     * @param version optimistic lock version
     */
    public record AdminCampaignRow(PricingService.ScheduledCampaign campaign, int version) {
    }

    /**
     * Result of editing a campaign.
     *
     * @param newVersion campaign version after the edit
     * @param before campaign as it was before the edit
     */
    public record CampaignUpdateOutcome(int newVersion, AdminCampaignRow before) {
    }

    private static final String CAMPAIGN_SELECT = """
            SELECT id, name, target_type, target_category, target_product_id,
                   discount_type, discount_value, starts_at, ends_at, is_active, version
            FROM campaigns""";

    private final TransactionManager tx;

    /**
     * Creates the admin operations service.
     *
     * @param tx JDBC transaction manager
     */
    public AdminOperationsService(TransactionManager tx) {
        this.tx = Objects.requireNonNull(tx, "tx");
    }

    /**
     * Lists users with PENDING seller applications.
     *
     * @param adminId authenticated admin user ID
     * @return pending seller applicants
     * @throws SQLException if a database error occurs
     */
    public List<AdminUserRow> listPendingSellers(int adminId) throws SQLException {
        return tx.readOnly(conn -> {
            requireAdmin(conn, adminId);
            return queryUsers(conn, """
                    SELECT id, username, full_name, email, role, seller_status, store_name, is_banned, version
                    FROM users
                    WHERE seller_status = 'PENDING' AND role = 'CUSTOMER'
                    ORDER BY id ASC
                    """);
        });
    }

    /**
     * Approves or rejects a pending seller application with optimistic locking and audit logging.
     *
     * @param adminId admin user ID
     * @param applicantUserId applicant user ID
     * @param approve true to approve (promotes to SELLER), false to reject
     * @param expectedVersion expected applicant version
     * @return new applicant version
     * @throws SQLException if a database error occurs
     */
    public int decideSellerApplication(int adminId, int applicantUserId, boolean approve, int expectedVersion)
            throws SQLException {
        return tx.inTransaction(conn -> {
            requireAdmin(conn, adminId);
            String sql = approve
                    ? """
                      UPDATE users
                      SET role = 'SELLER', seller_status = 'APPROVED', version = version + 1
                      WHERE id = ? AND role = 'CUSTOMER' AND seller_status = 'PENDING' AND version = ?
                      """
                    : """
                      UPDATE users
                      SET seller_status = 'REJECTED', version = version + 1
                      WHERE id = ? AND role = 'CUSTOMER' AND seller_status = 'PENDING' AND version = ?
                      """;
            try (PreparedStatement ps = conn.prepareStatement(sql)) {
                ps.setInt(1, applicantUserId);
                ps.setInt(2, expectedVersion);
                if (ps.executeUpdate() != 1) {
                    throw new IllegalStateException("msg.admin.application_conflict");
                }
            }
            insertAdminAction(conn, adminId, applicantUserId,
                    approve ? "APPROVE_SELLER" : "REJECT_SELLER", applicantUserId,
                    "PENDING", approve ? "APPROVED" : "REJECTED");
            return expectedVersion + 1;
        });
    }

    /**
     * Compensating Undo restoring a seller application back to CUSTOMER/PENDING. An approval cannot
     * be reverted once the seller has a product or a sale, so listings are never left without a seller.
     *
     * @param adminId admin user ID
     * @param applicantUserId applicant user ID
     * @param expectedVersion expected version after decision
     * @return undo outcome
     * @throws SQLException if a database error occurs
     */
    public UndoResult undoSellerDecision(int adminId, int applicantUserId, int expectedVersion) throws SQLException {
        return tx.inTransaction(conn -> {
            requireAdmin(conn, adminId);
            boolean approved;
            // Lock the applicant so no product can be listed between the check and the update.
            try (PreparedStatement ps = conn.prepareStatement(
                    "SELECT seller_status FROM users WHERE id = ? FOR UPDATE")) {
                ps.setInt(1, applicantUserId);
                try (ResultSet rs = ps.executeQuery()) {
                    approved = rs.next() && "APPROVED".equals(rs.getString("seller_status"));
                }
            }
            if (approved) {
                try (PreparedStatement ps = conn.prepareStatement("""
                        SELECT 1 FROM products WHERE seller_id = ?
                        UNION ALL SELECT 1 FROM order_items WHERE seller_id = ?
                        LIMIT 1
                        """)) {
                    ps.setInt(1, applicantUserId);
                    ps.setInt(2, applicantUserId);
                    try (ResultSet rs = ps.executeQuery()) {
                        if (rs.next()) {
                            return UndoResult.conflict("undo.conflict.seller_has_activity");
                        }
                    }
                }
            }
            String sql = """
                    UPDATE users
                    SET role = 'CUSTOMER', seller_status = 'PENDING', version = version + 1
                    WHERE id = ? AND seller_status IN ('APPROVED', 'REJECTED') AND version = ?
                    """;
            try (PreparedStatement ps = conn.prepareStatement(sql)) {
                ps.setInt(1, applicantUserId);
                ps.setInt(2, expectedVersion);
                if (ps.executeUpdate() != 1) {
                    return UndoResult.conflict("undo.conflict");
                }
            }
            return UndoResult.undone("undo.success");
        });
    }

    /**
     * Creates a new independent Carrier account (Admin only).
     * The input follows the same rules as customer registration.
     *
     * @param adminId admin user ID
     * @param username unique username
     * @param rawPassword temporary password (hashed via PBKDF2, never stored raw)
     * @param name first name
     * @param surname last name
     * @param email optional email
     * @return created carrier user ID
     * @throws IllegalArgumentException if a field is invalid or the username or email is taken
     * @throws SQLException if a database error occurs
     */
    public int createCarrierAccount(int adminId,
                                    String username,
                                    char[] rawPassword,
                                    String name,
                                    String surname,
                                    String email) throws SQLException {
        String cleanUsername = username == null ? "" : username.trim();
        String cleanName = name == null ? "" : name.trim();
        String cleanSurname = surname == null ? "" : surname.trim();
        String cleanEmail = email == null || email.isBlank() ? null : email.trim();

        Optional<String> validationError = InputValidator.username(cleanUsername)
                .or(() -> InputValidator.personName(cleanName, "Name"))
                .or(() -> InputValidator.personName(cleanSurname, "Surname"))
                .or(() -> cleanEmail == null ? Optional.empty() : InputValidator.email(cleanEmail))
                .or(() -> InputValidator.newPassword(rawPassword));
        if (validationError.isPresent()) {
            throw new IllegalArgumentException(validationError.get());
        }

        String hash = PasswordUtil.hash(rawPassword);
        java.util.Arrays.fill(rawPassword, '\0');
        String fullName = InputValidator.fullName(cleanName, cleanSurname);
        try {
            return insertCarrier(adminId, cleanUsername, hash, cleanName, cleanSurname, fullName, cleanEmail);
        } catch (SQLException error) {
            if (TransactionManager.isConstraintViolation(error)) {
                throw new IllegalArgumentException(cleanEmail == null
                        ? "msg.account.username_taken" : "msg.account.identity_taken", error);
            }
            throw error;
        }
    }

    private int insertCarrier(int adminId, String username, String hash, String name, String surname,
                              String fullName, String email) throws SQLException {
        return tx.inTransaction(conn -> {
            requireAdmin(conn, adminId);
            String sql = """
                    INSERT INTO users
                        (username, password_hash, name, surname, full_name, email,
                         role, seller_status, is_banned, version)
                    VALUES (?, ?, ?, ?, ?, ?, 'CARRIER', 'NONE', FALSE, 0)
                    """;
            try (PreparedStatement ps = conn.prepareStatement(sql, Statement.RETURN_GENERATED_KEYS)) {
                ps.setString(1, username);
                ps.setString(2, hash);
                ps.setString(3, name);
                ps.setString(4, surname);
                ps.setString(5, fullName);
                if (email == null) {
                    ps.setNull(6, java.sql.Types.VARCHAR);
                } else {
                    ps.setString(6, email);
                }
                ps.executeUpdate();
                try (ResultSet keys = ps.getGeneratedKeys()) {
                    int id = keys.next() ? keys.getInt(1) : 0;
                    insertAdminAction(conn, adminId, id, "CREATE_CARRIER", id, null, username);
                    return id;
                }
            }
        });
    }

    /**
     * Lists all registered users for Admin oversight.
     *
     * @param adminId admin user ID
     * @return all users ordered by ID
     * @throws SQLException if a database error occurs
     */
    public List<AdminUserRow> listAllUsers(int adminId) throws SQLException {
        return tx.readOnly(conn -> {
            requireAdmin(conn, adminId);
            return queryUsers(conn, """
                    SELECT id, username, full_name, email, role, seller_status, store_name, is_banned, version
                    FROM users
                    ORDER BY id ASC
                    """);
        });
    }

    /**
     * Lists all products for Admin oversight.
     *
     * @param adminId admin user ID
     * @return all products
     * @throws SQLException if a database error occurs
     */
    public List<AdminProductRow> listAllProducts(int adminId) throws SQLException {
        return tx.readOnly(conn -> {
            requireAdmin(conn, adminId);
            String sql = """
                    SELECT p.id, COALESCE(NULLIF(u.store_name, ''), u.full_name) AS seller_name,
                           p.name, p.category, p.base_price, p.stock_quantity, p.is_active
                    FROM products p
                    JOIN users u ON u.id = p.seller_id
                    ORDER BY p.id DESC
                    """;
            List<AdminProductRow> rows = new ArrayList<>();
            try (PreparedStatement ps = conn.prepareStatement(sql);
                 ResultSet rs = ps.executeQuery()) {
                while (rs.next()) {
                    rows.add(new AdminProductRow(
                            rs.getInt("id"),
                            rs.getString("seller_name"),
                            rs.getString("name"),
                            Product.Category.valueOf(rs.getString("category")),
                            rs.getBigDecimal("base_price"),
                            rs.getInt("stock_quantity"),
                            rs.getBoolean("is_active")));
                }
            }
            return rows;
        });
    }

    /**
     * Submits a user complaint (non-banned shopping-capable user, cannot report self).
     *
     * @param reporterId reporting user ID
     * @param reportedUserId target user ID
     * @param reason complaint description
     * @return created report ID
     * @throws SQLException if a database error occurs
     */
    public int submitUserReport(int reporterId, int reportedUserId, String reason) throws SQLException {
        if (reporterId <= 0) {
            throw new AuthorizationException("msg.admin.report_guest");
        }
        if (reporterId == reportedUserId) {
            throw new IllegalArgumentException("msg.admin.report_self");
        }
        String trimmed = reason == null ? "" : reason.trim();
        if (trimmed.length() < 5 || trimmed.length() > 500) {
            throw new IllegalArgumentException("msg.admin.report_reason");
        }
        return tx.inTransaction(conn -> {
            try (PreparedStatement check = conn.prepareStatement(
                    "SELECT role, is_banned FROM users WHERE id = ?")) {
                check.setInt(1, reporterId);
                try (ResultSet rs = check.executeQuery()) {
                    if (!rs.next() || rs.getBoolean("is_banned")) {
                        throw new AuthorizationException("msg.admin.report_denied");
                    }
                    AuthorizationGuard.requireShopping(Role.valueOf(rs.getString("role")));
                }
            }
            String sql = """
                    INSERT INTO user_reports (reporter_id, reported_user_id, reason, status, version)
                    VALUES (?, ?, ?, 'OPEN', 0)
                    """;
            try (PreparedStatement ps = conn.prepareStatement(sql, Statement.RETURN_GENERATED_KEYS)) {
                ps.setInt(1, reporterId);
                ps.setInt(2, reportedUserId);
                ps.setString(3, trimmed);
                ps.executeUpdate();
                try (ResultSet keys = ps.getGeneratedKeys()) {
                    return keys.next() ? keys.getInt(1) : 0;
                }
            }
        });
    }

    /**
     * Lists submitted complaints for Admin review.
     *
     * @param adminId admin user ID
     * @return user reports newest first
     * @throws SQLException if a database error occurs
     */
    public List<UserReportRow> listReports(int adminId) throws SQLException {
        return tx.readOnly(conn -> {
            requireAdmin(conn, adminId);
            String sql = """
                    SELECT r.id, r.reporter_id, rep.full_name AS reporter_name,
                           r.reported_user_id, tgt.full_name AS reported_name,
                           r.reason, r.status, r.admin_note, r.version
                    FROM user_reports r
                    JOIN users rep ON rep.id = r.reporter_id
                    JOIN users tgt ON tgt.id = r.reported_user_id
                    ORDER BY r.id DESC
                    """;
            List<UserReportRow> rows = new ArrayList<>();
            try (PreparedStatement ps = conn.prepareStatement(sql);
                 ResultSet rs = ps.executeQuery()) {
                while (rs.next()) {
                    rows.add(new UserReportRow(
                            rs.getInt("id"),
                            rs.getInt("reporter_id"),
                            rs.getString("reporter_name"),
                            rs.getInt("reported_user_id"),
                            rs.getString("reported_name"),
                            rs.getString("reason"),
                            rs.getString("status"),
                            rs.getString("admin_note"),
                            rs.getInt("version")));
                }
            }
            return rows;
        });
    }

    /**
     * Resolves an OPEN complaint as DISMISSED or ACTION_TAKEN.
     *
     * @param adminId admin user ID
     * @param reportId report ID
     * @param status DISMISSED or ACTION_TAKEN
     * @param note optional admin note
     * @param expectedVersion expected report version
     * @return incremented version
     * @throws SQLException if a database error occurs
     */
    public int resolveReport(int adminId, int reportId, String status, String note, int expectedVersion)
            throws SQLException {
        if (!"DISMISSED".equals(status) && !"ACTION_TAKEN".equals(status)) {
            throw new IllegalArgumentException("msg.admin.report_status");
        }
        return tx.inTransaction(conn -> {
            requireAdmin(conn, adminId);
            String sql = """
                    UPDATE user_reports
                    SET status = ?, reviewed_by_admin_id = ?, admin_note = ?,
                        reviewed_at = CURRENT_TIMESTAMP, version = version + 1
                    WHERE id = ? AND status = 'OPEN' AND version = ?
                    """;
            try (PreparedStatement ps = conn.prepareStatement(sql)) {
                ps.setString(1, status);
                ps.setInt(2, adminId);
                ps.setString(3, note == null ? "" : note.trim());
                ps.setInt(4, reportId);
                ps.setInt(5, expectedVersion);
                if (ps.executeUpdate() != 1) {
                    throw new IllegalStateException("msg.admin.report_conflict");
                }
            }
            insertAdminAction(conn, adminId, null, "RESOLVE_REPORT", reportId, "OPEN", status);
            return expectedVersion + 1;
        });
    }

    /**
     * Bans or unbans a non-admin user (Admin cannot ban self or another Admin).
     *
     * @param adminId admin user ID
     * @param targetUserId target user ID
     * @param ban true to ban, false to unban
     * @param reason ban reason
     * @param expectedVersion expected target user version
     * @return incremented target user version
     * @throws SQLException if a database error occurs
     */
    public int setUserBanStatus(int adminId, int targetUserId, boolean ban, String reason, int expectedVersion)
            throws SQLException {
        if (adminId == targetUserId) {
            throw new AuthorizationException("msg.admin.ban_self");
        }
        return tx.inTransaction(conn -> {
            requireAdmin(conn, adminId);
            // The audit row keeps the previous reason and time, so an undo can restore them exactly.
            String previousBanDetails;
            try (PreparedStatement check = conn.prepareStatement("""
                    SELECT role, JSON_OBJECT('reason', ban_reason,
                                             'bannedAt', DATE_FORMAT(banned_at, '%Y-%m-%d %H:%i:%s')) AS ban_details
                    FROM users WHERE id = ? FOR UPDATE
                    """)) {
                check.setInt(1, targetUserId);
                try (ResultSet rs = check.executeQuery()) {
                    if (!rs.next()) {
                        throw new IllegalArgumentException("msg.admin.user_missing");
                    }
                    if (Role.ADMIN == Role.valueOf(rs.getString("role"))) {
                        throw new AuthorizationException("msg.admin.ban_admin");
                    }
                    previousBanDetails = rs.getString("ban_details");
                }
            }
            String sql = ban
                    ? """
                      UPDATE users
                      SET is_banned = TRUE, banned_at = CURRENT_TIMESTAMP, ban_reason = ?, version = version + 1
                      WHERE id = ? AND is_banned = FALSE AND version = ?
                      """
                    : """
                      UPDATE users
                      SET is_banned = FALSE, banned_at = NULL, ban_reason = NULL, version = version + 1
                      WHERE id = ? AND is_banned = TRUE AND version = ?
                      """;
            try (PreparedStatement ps = conn.prepareStatement(sql)) {
                if (ban) {
                    ps.setString(1, reason == null || reason.isBlank() ? "Admin moderation" : reason.trim());
                    ps.setInt(2, targetUserId);
                    ps.setInt(3, expectedVersion);
                } else {
                    ps.setInt(1, targetUserId);
                    ps.setInt(2, expectedVersion);
                }
                if (ps.executeUpdate() != 1) {
                    throw new IllegalStateException("msg.admin.ban_conflict");
                }
            }
            insertAdminAction(conn, adminId, targetUserId, ban ? "BAN_USER" : "UNBAN_USER",
                    targetUserId, previousBanDetails, String.valueOf(ban));
            return expectedVersion + 1;
        });
    }

    /**
     * Compensating Undo for a ban/unban operation. Restores the ban flag together with the
     * previous reason and time, which are read from the action's audit row.
     *
     * @param adminId admin user ID
     * @param targetUserId target user ID
     * @param previousBanState prior ban flag to restore
     * @param expectedVersion expected version after ban/unban
     * @return undo outcome
     * @throws SQLException if a database error occurs
     */
    public UndoResult undoBanToggle(int adminId, int targetUserId, boolean previousBanState, int expectedVersion)
            throws SQLException {
        return tx.inTransaction(conn -> {
            requireAdmin(conn, adminId);
            int auditId;
            String previousBanDetails;
            try (PreparedStatement ps = conn.prepareStatement("""
                    SELECT id, before_snapshot FROM admin_actions
                    WHERE admin_id = ? AND target_user_id = ? AND action_type = ? AND is_undone = FALSE
                    ORDER BY id DESC LIMIT 1 FOR UPDATE
                    """)) {
                ps.setInt(1, adminId);
                ps.setInt(2, targetUserId);
                ps.setString(3, previousBanState ? "UNBAN_USER" : "BAN_USER");
                try (ResultSet rs = ps.executeQuery()) {
                    if (!rs.next()) {
                        return UndoResult.conflict("undo.conflict");
                    }
                    auditId = rs.getInt("id");
                    previousBanDetails = rs.getString("before_snapshot");
                }
            }
            String sql = """
                    UPDATE users
                    SET is_banned = ?, banned_at = JSON_VALUE(?, '$.bannedAt'),
                        ban_reason = JSON_VALUE(?, '$.reason'), version = version + 1
                    WHERE id = ? AND version = ?
                    """;
            try (PreparedStatement ps = conn.prepareStatement(sql)) {
                ps.setBoolean(1, previousBanState);
                ps.setString(2, previousBanDetails);
                ps.setString(3, previousBanDetails);
                ps.setInt(4, targetUserId);
                ps.setInt(5, expectedVersion);
                if (ps.executeUpdate() != 1) {
                    return UndoResult.conflict("undo.conflict");
                }
            }
            try (PreparedStatement ps = conn.prepareStatement(
                    "UPDATE admin_actions SET is_undone = TRUE WHERE id = ?")) {
                ps.setInt(1, auditId);
                ps.executeUpdate();
            }
            return UndoResult.undone("undo.success");
        });
    }

    /**
     * Lists all scheduled campaigns for Admin management.
     *
     * @param adminId admin user ID
     * @return campaigns newest first
     * @throws SQLException if a database error occurs
     */
    public List<AdminCampaignRow> listAllCampaigns(int adminId) throws SQLException {
        return tx.readOnly(conn -> {
            requireAdmin(conn, adminId);
            List<AdminCampaignRow> list = new ArrayList<>();
            try (PreparedStatement ps = conn.prepareStatement(CAMPAIGN_SELECT + " ORDER BY id DESC");
                 ResultSet rs = ps.executeQuery()) {
                while (rs.next()) {
                    list.add(readCampaign(rs));
                }
            }
            return list;
        });
    }

    /**
     * Creates a scheduled campaign with {@code [startsAt, endsAt)} bounds in Europe/Istanbul.
     *
     * @param adminId admin user ID
     * @param name campaign name
     * @param targetType ALL, CATEGORY, or PRODUCT
     * @param targetCategory required when CATEGORY
     * @param targetProductId required when PRODUCT
     * @param discountType PERCENTAGE or FIXED
     * @param discountValue positive discount value
     * @param startsAt inclusive start timestamp
     * @param endsAt exclusive end timestamp (must be strictly after startsAt)
     * @return created campaign ID
     * @throws SQLException if a database error occurs
     */
    public int createCampaign(int adminId,
                              String name,
                              PricingService.CampaignTargetType targetType,
                              Product.Category targetCategory,
                              Integer targetProductId,
                              Coupon.Type discountType,
                              BigDecimal discountValue,
                              LocalDateTime startsAt,
                              LocalDateTime endsAt) throws SQLException {
        validateCampaign(name, targetType, targetCategory, targetProductId,
                discountType, discountValue, startsAt, endsAt);
        return tx.inTransaction(conn -> {
            requireAdmin(conn, adminId);
            String sql = """
                    INSERT INTO campaigns
                        (created_by_admin_id, name, target_type, target_category, target_product_id,
                         discount_type, discount_value, starts_at, ends_at, is_active, version)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, TRUE, 0)
                    """;
            try (PreparedStatement ps = conn.prepareStatement(sql, Statement.RETURN_GENERATED_KEYS)) {
                ps.setInt(1, adminId);
                ps.setString(2, name.trim());
                ps.setString(3, targetType.name());
                if (targetType == PricingService.CampaignTargetType.CATEGORY && targetCategory != null) {
                    ps.setString(4, targetCategory.name());
                } else {
                    ps.setNull(4, java.sql.Types.VARCHAR);
                }
                if (targetType == PricingService.CampaignTargetType.PRODUCT && targetProductId != null) {
                    ps.setInt(5, targetProductId);
                } else {
                    ps.setNull(5, java.sql.Types.INTEGER);
                }
                ps.setString(6, discountType.name());
                ps.setBigDecimal(7, discountValue);
                ps.setTimestamp(8, Timestamp.valueOf(startsAt));
                ps.setTimestamp(9, Timestamp.valueOf(endsAt));
                ps.executeUpdate();
                try (ResultSet keys = ps.getGeneratedKeys()) {
                    int id = keys.next() ? keys.getInt(1) : 0;
                    insertAdminAction(conn, adminId, null, "CREATE_CAMPAIGN", id, null, name.trim());
                    return id;
                }
            }
        });
    }

    /**
     * Edits a campaign with the same validation as creation. Saving also reopens a deactivated campaign.
     *
     * @param adminId admin user ID
     * @param campaignId campaign ID
     * @param name campaign name
     * @param targetType ALL, CATEGORY, or PRODUCT
     * @param targetCategory required when CATEGORY
     * @param targetProductId required when PRODUCT
     * @param discountType PERCENTAGE or FIXED
     * @param discountValue positive discount value
     * @param startsAt inclusive start timestamp
     * @param endsAt exclusive end timestamp
     * @param expectedVersion expected campaign version
     * @return new version and the previous state needed by {@link #undoUpdateCampaign}
     * @throws SQLException if a database error occurs
     */
    public CampaignUpdateOutcome updateCampaign(int adminId,
                                                int campaignId,
                                                String name,
                                                PricingService.CampaignTargetType targetType,
                                                Product.Category targetCategory,
                                                Integer targetProductId,
                                                Coupon.Type discountType,
                                                BigDecimal discountValue,
                                                LocalDateTime startsAt,
                                                LocalDateTime endsAt,
                                                int expectedVersion) throws SQLException {
        validateCampaign(name, targetType, targetCategory, targetProductId,
                discountType, discountValue, startsAt, endsAt);
        PricingService.ScheduledCampaign edited = new PricingService.ScheduledCampaign(
                campaignId, name.trim(), targetType,
                targetType == PricingService.CampaignTargetType.CATEGORY ? targetCategory : null,
                targetType == PricingService.CampaignTargetType.PRODUCT ? targetProductId : null,
                discountType, discountValue, startsAt, endsAt, true);
        return tx.inTransaction(conn -> {
            requireAdmin(conn, adminId);
            AdminCampaignRow before;
            try (PreparedStatement ps = conn.prepareStatement(CAMPAIGN_SELECT + " WHERE id = ? FOR UPDATE")) {
                ps.setInt(1, campaignId);
                try (ResultSet rs = ps.executeQuery()) {
                    if (!rs.next()) {
                        throw new IllegalArgumentException("admin.error.campaign_missing");
                    }
                    before = readCampaign(rs);
                }
            }
            if (writeCampaign(conn, edited, expectedVersion) != 1) {
                throw new IllegalStateException("admin.error.campaign_conflict");
            }
            insertAdminAction(conn, adminId, null, "UPDATE_CAMPAIGN", campaignId,
                    before.campaign().toString(), edited.toString());
            return new CampaignUpdateOutcome(expectedVersion + 1, before);
        });
    }

    /**
     * Compensating Undo restoring a campaign to its state before an edit, including its active flag.
     *
     * @param adminId admin user ID
     * @param before state returned by {@link #updateCampaign}
     * @param expectedVersion expected version after the edit
     * @return undo outcome
     * @throws SQLException if a database error occurs
     */
    public UndoResult undoUpdateCampaign(int adminId, AdminCampaignRow before, int expectedVersion)
            throws SQLException {
        Objects.requireNonNull(before, "before");
        return tx.inTransaction(conn -> {
            requireAdmin(conn, adminId);
            if (writeCampaign(conn, before.campaign(), expectedVersion) != 1) {
                return UndoResult.conflict("undo.conflict.version");
            }
            try (PreparedStatement ps = conn.prepareStatement("""
                    UPDATE admin_actions SET is_undone = TRUE
                    WHERE admin_id = ? AND action_type = 'UPDATE_CAMPAIGN'
                      AND target_entity_id = ? AND is_undone = FALSE
                    ORDER BY id DESC LIMIT 1
                    """)) {
                ps.setInt(1, adminId);
                ps.setInt(2, before.campaign().id());
                ps.executeUpdate();
            }
            return UndoResult.undone("undo.success");
        });
    }

    /**
     * Deactivates a scheduled campaign with optimistic locking.
     *
     * @param adminId admin user ID
     * @param campaignId campaign ID
     * @param expectedVersion expected campaign version
     * @return incremented version
     * @throws SQLException if a database error occurs
     */
    public int deactivateCampaign(int adminId, int campaignId, int expectedVersion) throws SQLException {
        return tx.inTransaction(conn -> {
            requireAdmin(conn, adminId);
            String sql = """
                    UPDATE campaigns
                    SET is_active = FALSE, version = version + 1
                    WHERE id = ? AND is_active = TRUE AND version = ?
                    """;
            try (PreparedStatement ps = conn.prepareStatement(sql)) {
                ps.setInt(1, campaignId);
                ps.setInt(2, expectedVersion);
                if (ps.executeUpdate() != 1) {
                    throw new IllegalStateException("msg.admin.campaign_inactive");
                }
            }
            insertAdminAction(conn, adminId, null, "DEACTIVATE_CAMPAIGN", campaignId, "ACTIVE", "INACTIVE");
            return expectedVersion + 1;
        });
    }

    /**
     * Compensating Undo restoring a deactivated campaign back to active.
     *
     * @param adminId admin user ID
     * @param campaignId campaign ID
     * @param expectedVersion expected version after deactivation
     * @return undo outcome
     * @throws SQLException if a database error occurs
     */
    public UndoResult undoDeactivateCampaign(int adminId, int campaignId, int expectedVersion) throws SQLException {
        return tx.inTransaction(conn -> {
            requireAdmin(conn, adminId);
            String sql = """
                    UPDATE campaigns
                    SET is_active = TRUE, version = version + 1
                    WHERE id = ? AND is_active = FALSE AND version = ?
                    """;
            try (PreparedStatement ps = conn.prepareStatement(sql)) {
                ps.setInt(1, campaignId);
                ps.setInt(2, expectedVersion);
                if (ps.executeUpdate() != 1) {
                    return UndoResult.conflict("undo.conflict");
                }
            }
            return UndoResult.undone("undo.success");
        });
    }

    private void validateCampaign(String name,
                                  PricingService.CampaignTargetType targetType,
                                  Product.Category targetCategory,
                                  Integer targetProductId,
                                  Coupon.Type discountType,
                                  BigDecimal discountValue,
                                  LocalDateTime startsAt,
                                  LocalDateTime endsAt) {
        if (name == null || name.isBlank() || targetType == null || discountType == null
                || discountValue == null || discountValue.signum() <= 0
                || startsAt == null || endsAt == null || !endsAt.isAfter(startsAt)
                || (targetType == PricingService.CampaignTargetType.CATEGORY && targetCategory == null)
                || (targetType == PricingService.CampaignTargetType.PRODUCT && targetProductId == null)) {
            throw new IllegalArgumentException("admin.error.campaign_invalid");
        }
        if (discountType == Coupon.Type.PERCENTAGE && discountValue.compareTo(new BigDecimal("100")) > 0) {
            throw new IllegalArgumentException("admin.error.campaign_percent");
        }
    }

    private AdminCampaignRow readCampaign(ResultSet rs) throws SQLException {
        String category = rs.getString("target_category");
        return new AdminCampaignRow(new PricingService.ScheduledCampaign(
                rs.getInt("id"),
                rs.getString("name"),
                PricingService.CampaignTargetType.valueOf(rs.getString("target_type")),
                category == null ? null : Product.Category.valueOf(category),
                (Integer) rs.getObject("target_product_id"),
                Coupon.Type.valueOf(rs.getString("discount_type")),
                rs.getBigDecimal("discount_value"),
                rs.getTimestamp("starts_at").toLocalDateTime(),
                rs.getTimestamp("ends_at").toLocalDateTime(),
                rs.getBoolean("is_active")), rs.getInt("version"));
    }

    private int writeCampaign(Connection conn, PricingService.ScheduledCampaign campaign, int expectedVersion)
            throws SQLException {
        try (PreparedStatement ps = conn.prepareStatement("""
                UPDATE campaigns
                SET name = ?, target_type = ?, target_category = ?, target_product_id = ?,
                    discount_type = ?, discount_value = ?, starts_at = ?, ends_at = ?,
                    is_active = ?, version = version + 1
                WHERE id = ? AND version = ?
                """)) {
            ps.setString(1, campaign.name());
            ps.setString(2, campaign.targetType().name());
            ps.setString(3, campaign.targetCategory() == null ? null : campaign.targetCategory().name());
            ps.setObject(4, campaign.targetProductId());
            ps.setString(5, campaign.discountType().name());
            ps.setBigDecimal(6, campaign.discountValue());
            ps.setTimestamp(7, Timestamp.valueOf(campaign.startsAt()));
            ps.setTimestamp(8, Timestamp.valueOf(campaign.endsAt()));
            ps.setBoolean(9, campaign.active());
            ps.setInt(10, campaign.id());
            ps.setInt(11, expectedVersion);
            return ps.executeUpdate();
        }
    }

    private void requireAdmin(Connection conn, int adminId) throws SQLException {
        if (adminId <= 0) {
            throw new AuthorizationException("msg.auth.admin_required");
        }
        try (PreparedStatement ps = conn.prepareStatement("SELECT role, is_banned FROM users WHERE id = ?")) {
            ps.setInt(1, adminId);
            try (ResultSet rs = ps.executeQuery()) {
                if (!rs.next() || rs.getBoolean("is_banned")) {
                    throw new AuthorizationException("msg.auth.admin_unavailable");
                }
                AuthorizationGuard.requireAdmin(Role.valueOf(rs.getString("role")));
            }
        }
    }

    private List<AdminUserRow> queryUsers(Connection conn, String sql) throws SQLException {
        List<AdminUserRow> rows = new ArrayList<>();
        try (PreparedStatement ps = conn.prepareStatement(sql);
             ResultSet rs = ps.executeQuery()) {
            while (rs.next()) {
                rows.add(new AdminUserRow(
                        rs.getInt("id"),
                        rs.getString("username"),
                        rs.getString("full_name"),
                        rs.getString("email"),
                        Role.valueOf(rs.getString("role")),
                        rs.getString("seller_status"),
                        rs.getString("store_name"),
                        rs.getBoolean("is_banned"),
                        rs.getInt("version")));
            }
        }
        return rows;
    }

    private void insertAdminAction(Connection conn, int adminId, Integer targetUserId,
                                   String actionType, int entityId, String beforeSnap, String afterSnap)
            throws SQLException {
        String sql = """
                INSERT INTO admin_actions
                    (admin_id, target_user_id, action_type, target_entity_id, before_snapshot, after_snapshot)
                VALUES (?, ?, ?, ?, ?, ?)
                """;
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setInt(1, adminId);
            if (targetUserId == null) {
                ps.setNull(2, java.sql.Types.INTEGER);
            } else {
                ps.setInt(2, targetUserId);
            }
            ps.setString(3, actionType);
            ps.setInt(4, entityId);
            ps.setString(5, beforeSnap);
            ps.setString(6, afterSnap);
            ps.executeUpdate();
        }
    }

    /**
     * Retracts an unreviewed report without deleting its history.
     * @param actor reporting account
     * @param id report identifier
     * @return undo outcome
     * @throws SQLException on storage failure
     */
    public UndoResult retractReport(int actor, int id) throws SQLException {
        return tx.inTransaction(c -> {
            AuthorizationGuard.requireCustomerCapable(AuthorizationGuard.jdbcLookup(c), actor);
            try (var ps = c.prepareStatement("UPDATE user_reports SET status='RETRACTED', version=version+1 "
                    + "WHERE id=? AND reporter_id=? AND status='OPEN' AND version=0")) {
                ps.setInt(1,id);
                ps.setInt(2,actor);
                return ps.executeUpdate()==1 ? UndoResult.undone("undo.success") : UndoResult.conflict("undo.conflict.version");
            }
        });
    }

    /**
     * Reverses a new administrative object or a review while preserving the audit trail.
     * @param actor administrator
     * @param kind recorded action type
     * @param id entity identifier
     * @param version expected row revision
     * @return conflict if a later operation superseded the action
     * @throws SQLException on storage failure
     */
    public UndoResult reverseAction(int actor, String kind, int id, int version) throws SQLException {
        return tx.inTransaction(c -> {
            requireAdmin(c, actor);
            String sql = switch (kind) {
                case "CREATE_CARRIER" -> "UPDATE users SET is_banned=TRUE,banned_at=NOW(),ban_reason='Creation reversed',"
                        + " version=version+1 WHERE id=? AND version=? AND role='CARRIER' AND is_banned=FALSE"
                        + " AND NOT EXISTS(SELECT 1 FROM orders WHERE carrier_id=users.id)";
                case "CREATE_CAMPAIGN" -> "UPDATE campaigns SET is_active=FALSE,version=version+1"
                        + " WHERE id=? AND version=? AND is_active=TRUE";
                case "RESOLVE_REPORT" -> "UPDATE user_reports SET status='OPEN',reviewed_by_admin_id=NULL,"
                        + "admin_note=NULL,reviewed_at=NULL,version=version+1 WHERE id=? AND version=? AND status IN ('ACTION_TAKEN','DISMISSED')";
                default -> throw new IllegalArgumentException("Unknown action");
            };
            int audit;
            try (var q=c.prepareStatement("SELECT id FROM admin_actions WHERE admin_id=? AND action_type=?"
                    + " AND target_entity_id=? AND is_undone=FALSE ORDER BY id DESC LIMIT 1 FOR UPDATE")) {
                q.setInt(1,actor);q.setString(2,kind);q.setInt(3,id);
                try(var rows=q.executeQuery()){
                    if(!rows.next())return UndoResult.conflict("undo.conflict.version");
                    audit=rows.getInt(1);
                }
            }
            try(var ps=c.prepareStatement(sql)){
                ps.setInt(1,id);ps.setInt(2,version);
                if(ps.executeUpdate()!=1)return UndoResult.conflict("undo.conflict.version");
            }
            try(var ps=c.prepareStatement("UPDATE admin_actions SET is_undone=TRUE WHERE id=?")){
                ps.setInt(1,audit);ps.executeUpdate();
            }
            return UndoResult.undone("undo.success");
        });
    }
}
