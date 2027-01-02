package edu.khas.cmpe343.cart;

import edu.khas.cmpe343.account.AuthorizationException;
import edu.khas.cmpe343.account.AuthorizationGuard;
import edu.khas.cmpe343.checkout.CampaignRepository;
import edu.khas.cmpe343.checkout.Coupon;
import edu.khas.cmpe343.checkout.PricingPolicy;
import edu.khas.cmpe343.checkout.PricingService;
import edu.khas.cmpe343.config.AppClock;
import edu.khas.cmpe343.config.TransactionManager;
import edu.khas.cmpe343.product.Product;
import edu.khas.cmpe343.product.ProductRepository;
import edu.khas.cmpe343.undo.UndoResult;

import java.math.BigDecimal;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;

/**
 * Service-layer shopping cart CRUD and live itemized pricing preview backed by the single
 * {@link PricingService}.
 *
 * <p>Enforces {@link AuthorizationGuard#requireCustomerCapable} on every operation so Guests,
 * Carriers and banned users are denied in the service layer as well as the UI.</p>
 */
public class CartService {

    /**
     * Outcome of a cart mutation carrying prior quantity for compensating Undo.
     *
     * @param productId affected product ID
     * @param previousQuantity quantity before the mutation (0 if not previously in cart)
     * @param newQuantity quantity after the mutation (0 if removed)
     */
    public record CartMutationOutcome(int productId, int previousQuantity, int newQuantity) {
    }

    /**
     * Full cart preview including itemized pricing, available coupons and evaluation timestamp.
     *
     * @param summary itemized breakdown from {@link PricingService}
     * @param availableCoupons unused coupons owned by the customer
     * @param selectedCouponId selected coupon ID, or null
     * @param evaluatedAt timestamp used for scheduled campaign evaluation
     * @param unavailableLines lines left out of the price; the user can remove them
     */
    public record CartPreview(
            PricingService.DetailedPriceSummary summary,
            List<Coupon> availableCoupons,
            Integer selectedCouponId,
            LocalDateTime evaluatedAt,
            List<UnavailableLine> unavailableLines
    ) {
    }

    /**
     * Cart line that cannot be bought right now.
     *
     * @param productId product ID, usable with {@link CartService#removeItem}
     * @param productName product name, empty if the product is gone
     * @param quantity quantity in the cart
     * @param reasonKey i18n key explaining why
     */
    public record UnavailableLine(int productId, String productName, int quantity, String reasonKey) {
    }

    private final TransactionManager tx;
    private final PricingService pricingService;
    private final PricingPolicy pricingPolicy;
    private final AppClock clock;
    private final ProductRepository productRepository = new ProductRepository();
    private final CampaignRepository campaignRepository = new CampaignRepository();

    /**
     * Creates a cart service using the unified pricing engine and clock.
     *
     * @param tx transaction manager
     * @param pricingService unified pricing service
     * @param pricingPolicy configurable shipping and loyalty policy
     * @param clock injectable application clock
     */
    public CartService(TransactionManager tx,
                       PricingService pricingService,
                       PricingPolicy pricingPolicy,
                       AppClock clock) {
        this.tx = Objects.requireNonNull(tx, "tx");
        this.pricingService = Objects.requireNonNull(pricingService, "pricingService");
        this.pricingPolicy = Objects.requireNonNull(pricingPolicy, "pricingPolicy");
        this.clock = Objects.requireNonNull(clock, "clock");
    }

    /**
     * Adds quantity to a customer's cart after checking role, ban status, active listing and stock.
     *
     * @param userId authenticated customer-capable user ID
     * @param productId target product ID
     * @param quantityToAdd positive quantity to add
     * @return mutation outcome for compensating undo
     * @throws SQLException if a database error occurs
     */
    public CartMutationOutcome addItem(int userId, int productId, int quantityToAdd) throws SQLException {
        if (quantityToAdd <= 0) {
            throw new IllegalArgumentException("msg.cart.quantity_positive");
        }
        return saveQuantity(userId, productId, quantityToAdd, true);
    }

    /**
     * Replaces the quantity of a product already in the customer's cart.
     *
     * @param userId authenticated customer-capable user ID
     * @param productId target product ID
     * @param newQuantity positive replacement quantity
     * @return mutation outcome for compensating undo
     * @throws SQLException if a database error occurs
     */
    public CartMutationOutcome updateQuantity(int userId, int productId, int newQuantity) throws SQLException {
        if (newQuantity <= 0) {
            throw new IllegalArgumentException("msg.cart.quantity_positive");
        }
        return saveQuantity(userId, productId, newQuantity, false);
    }

    /**
     * Removes a product line from the customer's cart.
     *
     * @param userId authenticated customer-capable user ID
     * @param productId target product ID
     * @return mutation outcome containing previous quantity for compensating undo
     * @throws SQLException if a database error occurs
     */
    public CartMutationOutcome removeItem(int userId, int productId) throws SQLException {
        return tx.inTransaction(conn -> {
            AuthorizationGuard.requireCustomerCapable(AuthorizationGuard.jdbcLookup(conn), userId);
            int previous = findQuantityForUpdate(conn, userId, productId);
            if (previous == 0) {
                throw new IllegalArgumentException("msg.cart.not_in_cart");
            }
            deleteLine(conn, userId, productId);
            return new CartMutationOutcome(productId, previous, 0);
        });
    }

    /**
     * Compensating undo for a cart add/update/remove operation, verifying current quantity
     * matches {@code expectedCurrentQuantity} and validating stock if re-adding units.
     *
     * @param userId acting user ID
     * @param productId affected product ID
     * @param restoreQuantity quantity to restore (0 removes the line)
     * @param expectedCurrentQuantity quantity expected right before undo (conflict guard)
     * @return structured undo result
     */
    public UndoResult undoCartChange(int userId,
                                     int productId,
                                     int restoreQuantity,
                                     int expectedCurrentQuantity) {
        try {
            return tx.inTransaction(conn -> {
                try {
                    AuthorizationGuard.requireCustomerCapable(AuthorizationGuard.jdbcLookup(conn), userId);
                } catch (AuthorizationException denied) {
                    return UndoResult.unauthorized("auth.error.banned");
                }
                int current = findQuantityForUpdate(conn, userId, productId);
                if (current != expectedCurrentQuantity) {
                    return UndoResult.conflict(
                            "undo.conflict.version");
                }
                if (restoreQuantity == 0) {
                    if (current > 0) {
                        deleteLine(conn, userId, productId);
                    }
                    return UndoResult.undone("undo.success");
                }
                Optional<Product> productOpt = productRepository.findByIdFinal(conn, productId, false);
                if (productOpt.isEmpty() || !productOpt.get().isActive()
                        || productOpt.get().getStockQuantity() < restoreQuantity
                        || !productRepository.hasApprovedSeller(conn, productId)) {
                    return UndoResult.conflict(
                            "undo.conflict.stock");
                }
                writeLine(conn, userId, productId, restoreQuantity, current > 0);
                return UndoResult.undone("undo.success");
            });
        } catch (SQLException error) {
            return UndoResult.failed("undo.failed", "");
        }
    }

    /**
     * Computes a live itemized cart preview using the single {@link PricingService}, including
     * 2x low-stock pricing, active scheduled campaigns, loyalty discount, optional coupon and shipping.
     *
     * @param userId authenticated customer-capable user ID
     * @param selectedCouponId optional coupon ID owned by {@code userId}, or null
     * @return complete live cart preview
     * @throws SQLException if a database error occurs
     */
    public CartPreview previewCart(int userId, Integer selectedCouponId) throws SQLException {
        return tx.readOnly(conn -> {
            AuthorizationGuard.requireCustomerCapable(AuthorizationGuard.jdbcLookup(conn), userId);
            LocalDateTime now = clock.nowDateTime();
            Map<Integer, Integer> cartLines = loadCartLines(conn, userId);
            List<PricingService.ScheduledCampaign> activeCampaigns = campaignRepository.findActiveAt(conn, now);
            BigDecimal loyaltySpend = loadLoyaltySpend(conn, userId);
            List<Coupon> availableCoupons = loadAvailableCoupons(conn, userId);

            Coupon selectedCoupon = null;
            if (selectedCouponId != null) {
                selectedCoupon = availableCoupons.stream()
                        .filter(c -> c.id() == selectedCouponId)
                        .findFirst()
                        .orElseThrow(() -> new IllegalArgumentException("msg.cart.coupon_unavailable"));
            }

            List<PricingService.LineInput> lineInputs = new ArrayList<>();
            List<UnavailableLine> unavailable = new ArrayList<>();
            for (Map.Entry<Integer, Integer> entry : cartLines.entrySet()) {
                int productId = entry.getKey();
                int quantity = entry.getValue();
                Product product = productRepository.findByIdFinal(conn, productId, false).orElse(null);
                String reason = unavailableReason(conn, product, productId, quantity);
                if (reason != null) {
                    unavailable.add(new UnavailableLine(
                            productId, product == null ? "" : product.getName(), quantity, reason));
                    continue;
                }
                lineInputs.add(new PricingService.LineInput(
                        product.getId(),
                        product.getSellerId(),
                        product.getName(),
                        product.getCategory(),
                        product.getUnitPrice(),
                        product.getVatPercent(),
                        product.getStockQuantity(),
                        product.getStockThreshold(),
                        quantity
                ));
            }

            PricingService.DetailedPriceSummary summary = pricingService.calculateDetailedQuote(
                    lineInputs, activeCampaigns, loyaltySpend, selectedCoupon, pricingPolicy, now);

            return new CartPreview(summary, availableCoupons, selectedCouponId, now, List.copyOf(unavailable));
        });
    }

    private String unavailableReason(Connection conn, Product product, int productId, int quantity)
            throws SQLException {
        if (product == null) {
            return "msg.cart.reason_missing";
        }
        if (!product.isActive()) {
            return "msg.cart.reason_inactive";
        }
        if (!productRepository.hasApprovedSeller(conn, productId)) {
            return "msg.cart.reason_seller";
        }
        return product.getStockQuantity() < quantity ? "msg.cart.reason_stock" : null;
    }

    private CartMutationOutcome saveQuantity(int userId, int productId, int qty, boolean add)
            throws SQLException {
        return tx.inTransaction(conn -> {
            AuthorizationGuard.requireCustomerCapable(AuthorizationGuard.jdbcLookup(conn), userId);
            int current = findQuantityForUpdate(conn, userId, productId);
            if (!add && current == 0) {
                throw new IllegalArgumentException("msg.cart.not_in_cart");
            }
            Product product = productRepository.findByIdFinal(conn, productId, false)
                    .filter(Product::isActive)
                    .orElseThrow(() -> new IllegalArgumentException("msg.cart.product_unavailable"));
            if (!productRepository.hasApprovedSeller(conn, productId)) {
                throw new IllegalArgumentException("msg.cart.product_unavailable");
            }
            if (product.getStockQuantity() <= 0) {
                throw new IllegalArgumentException("msg.cart.out_of_stock");
            }
            long requested = add ? (long) current + qty : qty;
            if (requested > product.getStockQuantity()) {
                throw new IllegalArgumentException("msg.cart.insufficient_stock");
            }
            writeLine(conn, userId, productId, (int) requested, current > 0);
            return new CartMutationOutcome(productId, current, (int) requested);
        });
    }

    private int findQuantityForUpdate(Connection conn, int userId, int productId) throws SQLException {
        String sql = "SELECT quantity FROM cart_items WHERE user_id = ? AND product_id = ? FOR UPDATE";
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setInt(1, userId);
            ps.setInt(2, productId);
            try (ResultSet rs = ps.executeQuery()) {
                return rs.next() ? rs.getInt("quantity") : 0;
            }
        }
    }

    private void writeLine(Connection conn, int userId, int productId, int quantity, boolean exists)
            throws SQLException {
        String sql = exists
                ? "UPDATE cart_items SET quantity = ? WHERE user_id = ? AND product_id = ?"
                : "INSERT INTO cart_items (quantity, user_id, product_id) VALUES (?, ?, ?)";
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setInt(1, quantity);
            ps.setInt(2, userId);
            ps.setInt(3, productId);
            ps.executeUpdate();
        }
    }

    private void deleteLine(Connection conn, int userId, int productId) throws SQLException {
        String sql = "DELETE FROM cart_items WHERE user_id = ? AND product_id = ?";
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setInt(1, userId);
            ps.setInt(2, productId);
            ps.executeUpdate();
        }
    }

    private Map<Integer, Integer> loadCartLines(Connection conn, int userId) throws SQLException {
        String sql = "SELECT product_id, quantity FROM cart_items WHERE user_id = ? ORDER BY product_id ASC";
        Map<Integer, Integer> lines = new LinkedHashMap<>();
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setInt(1, userId);
            try (ResultSet rs = ps.executeQuery()) {
                while (rs.next()) {
                    lines.put(rs.getInt("product_id"), rs.getInt("quantity"));
                }
            }
        }
        return lines;
    }

    private BigDecimal loadLoyaltySpend(Connection conn, int userId) throws SQLException {
        String sql = "SELECT loyalty_spend_total FROM users WHERE id = ?";
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setInt(1, userId);
            try (ResultSet rs = ps.executeQuery()) {
                if (rs.next()) {
                    BigDecimal val = rs.getBigDecimal(1);
                    return val == null ? BigDecimal.ZERO : val;
                }
            }
        }
        return BigDecimal.ZERO;
    }

    private List<Coupon> loadAvailableCoupons(Connection conn, int userId) throws SQLException {
        String sql = """
                SELECT id, discount_type, discount_value
                FROM coupons
                WHERE customer_id = ? AND status = 'AVAILABLE' AND used_order_id IS NULL
                ORDER BY id ASC
                """;
        List<Coupon> coupons = new ArrayList<>();
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setInt(1, userId);
            try (ResultSet rs = ps.executeQuery()) {
                while (rs.next()) {
                    coupons.add(new Coupon(
                            rs.getInt("id"),
                            Coupon.Type.valueOf(rs.getString("discount_type")),
                            rs.getBigDecimal("discount_value")
                    ));
                }
            }
        }
        return List.copyOf(coupons);
    }
}
