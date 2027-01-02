package edu.khas.cmpe343.ui;

import edu.khas.cmpe343.account.SessionUser;
import edu.khas.cmpe343.cart.CartService;
import edu.khas.cmpe343.checkout.Coupon;
import edu.khas.cmpe343.checkout.InvoicePdfExporter;
import edu.khas.cmpe343.checkout.OrderFulfillmentService;
import edu.khas.cmpe343.checkout.PricingService;
import edu.khas.cmpe343.checkout.WalletCardService;
import edu.khas.cmpe343.undo.UndoResult;
import edu.khas.cmpe343.undo.UndoableCommand;
import javafx.animation.KeyFrame;
import javafx.animation.Timeline;
import javafx.beans.property.SimpleStringProperty;
import javafx.event.ActionEvent;
import javafx.fxml.FXML;
import javafx.scene.control.Button;
import javafx.scene.control.ComboBox;
import javafx.scene.control.Label;
import javafx.scene.control.ListCell;
import javafx.scene.control.ListView;
import javafx.scene.layout.HBox;
import javafx.scene.layout.Priority;
import javafx.scene.layout.VBox;
import javafx.scene.control.TableColumn;
import javafx.scene.control.TableView;
import javafx.util.Duration;
import javafx.geometry.Pos;

import java.math.RoundingMode;
import java.time.Instant;
import java.util.Objects;
import java.util.UUID;
import java.util.function.Consumer;

/**
 * Controller for {@code /fxml/cart_view.fxml}.
 *
 * <p>Displays live cart items and itemized pricing from the single {@link PricingService},
 * supports quantity adjustments and removal with compensating Undo, and automatically
 * re-evaluates scheduled campaigns while the screen stays open.</p>
 */
public final class CartController implements DisposableView, Refreshable {

    @FXML
    private Label headingLabel;
    @FXML
    private Button retryButton;
    @FXML
    private Label feedbackLabel;
    @FXML
    private TableView<PricingService.PricedLine> cartTable;
    @FXML
    private TableColumn<PricingService.PricedLine, String> productColumn;
    @FXML
    private TableColumn<PricingService.PricedLine, String> qtyColumn;
    @FXML
    private TableColumn<PricingService.PricedLine, String> unitPriceColumn;
    @FXML
    private TableColumn<PricingService.PricedLine, String> campaignColumn;
    @FXML
    private TableColumn<PricingService.PricedLine, String> vatColumn;
    @FXML
    private TableColumn<PricingService.PricedLine, String> lineTotalColumn;
    @FXML
    private VBox unavailableBox;
    @FXML
    private Label unavailableTitleLabel;
    @FXML
    private ListView<CartService.UnavailableLine> unavailableList;
    @FXML
    private Button decreaseQtyButton;
    @FXML
    private Button increaseQtyButton;
    @FXML
    private Button removeItemButton;
    @FXML
    private ComboBox<CouponOption> couponComboBox;
    @FXML
    private Label summaryHeadingLabel;
    @FXML
    private Label itemsTotalLabel;
    @FXML
    private Label campaignDiscountLabel;
    @FXML
    private Label loyaltyDiscountLabel;
    @FXML
    private Label couponDiscountLabel;
    @FXML
    private Label shippingLabel;
    @FXML
    private Label grandTotalLabel;
    @FXML
    private ComboBox<OrderFulfillmentService.PaymentMethod> paymentMethodCombo;
    @FXML
    private ComboBox<WalletController.CardOption> savedCardCombo;
    @FXML
    private Button checkoutButton;

    /**
     * ComboBox option wrapper allowing explicit "No Coupon" selection.
     *
     * @param couponId coupon primary key, or {@code null} for no coupon
     * @param label localized display label
     */
    public record CouponOption(Integer couponId, String label) {
        @Override
        public String toString() {
            return label;
        }
    }

    private AppServices services;
    private Timeline campaignRefreshTimer;
    private PricingService.DetailedPriceSummary displayedQuote;
    private boolean bindingCoupons;
    private long previewRequest;
    private String pendingIdempotencyKey = UUID.randomUUID().toString();
    private CartService.CartPreview lastPreview;
    private StatusText status;
    private boolean loadFailed;
    private boolean checkingOut;
    private boolean mutating;

    private final Consumer<AppLocale> localeListener = locale -> relocalize();

    /** Creates the cart controller instantiated by {@link javafx.fxml.FXMLLoader}. */
    public CartController() {
    }

    /**
     * Binds shared services and starts periodic campaign-schedule refresh while this screen is open.
     *
     * @param services shared services container
     */
    public void bind(AppServices services) {
        this.services = Objects.requireNonNull(services, "services");
        this.status = new StatusText(feedbackLabel);
        setupTable();
        setupUnavailableList();
        couponComboBox.setOnAction(e -> {
            if (!bindingCoupons) {
                displayedQuote = null;
                refreshCartAsync();
            }
        });
        if (paymentMethodCombo != null) {
            paymentMethodCombo.getItems().setAll(
                    OrderFulfillmentService.PaymentMethod.WALLET,
                    OrderFulfillmentService.PaymentMethod.CREDIT_CARD);
            paymentMethodCombo.getSelectionModel().select(OrderFulfillmentService.PaymentMethod.WALLET);
            paymentMethodCombo.setOnAction(e -> updateCardComboVisibility());
            updateCardComboVisibility();
        }
        services.i18n().addLocaleListener(localeListener);
        applyLocalizedText();
        updateControls();
        refreshCartAsync();
        loadSavedCardsAsync();

        // Automatically activate/expire scheduled campaigns while the cart stays open
        campaignRefreshTimer = new Timeline(new KeyFrame(Duration.seconds(30), e -> refreshCartAsync()));
        campaignRefreshTimer.setCycleCount(Timeline.INDEFINITE);
        campaignRefreshTimer.play();
    }

    /**
     * Stops the periodic campaign refresh timer and detaches listeners when leaving the cart screen.
     */
    @Override
    public void dispose() {
        if (services != null) {
            services.i18n().removeLocaleListener(localeListener);
        }
        if (campaignRefreshTimer != null) {
            campaignRefreshTimer.stop();
        }
    }

    /**
     * Refreshes cart items and pricing preview on user Retry/Refresh.
     *
     * @param event button action event
     */
    @FXML
    public void onRefreshCart(ActionEvent event) {
        refreshCartAsync();
    }

    /**
     * Increments the selected cart line's quantity by 1 with compensating Undo.
     *
     * @param event button action event
     */
    @FXML
    public void onIncreaseQuantity(ActionEvent event) {
        PricingService.PricedLine line = cartTable.getSelectionModel().getSelectedItem();
        if (line != null) {
            mutateQuantityAsync(line.productId(), line.productName(), line.quantity() + 1);
        }
    }

    /**
     * Decrements the selected cart line's quantity by 1 (or removes if 1) with compensating Undo.
     *
     * @param event button action event
     */
    @FXML
    public void onDecreaseQuantity(ActionEvent event) {
        PricingService.PricedLine line = cartTable.getSelectionModel().getSelectedItem();
        if (line == null) {
            return;
        }
        if (line.quantity() <= 1) {
            removeLineAsync(line.productId(), line.productName());
        } else {
            mutateQuantityAsync(line.productId(), line.productName(), line.quantity() - 1);
        }
    }

    /**
     * Removes the selected product from the cart with compensating Undo.
     *
     * @param event button action event
     */
    @FXML
    public void onRemoveSelected(ActionEvent event) {
        PricingService.PricedLine line = cartTable.getSelectionModel().getSelectedItem();
        if (line != null) {
            removeLineAsync(line.productId(), line.productName());
        }
    }

    @Override
    public void reload() {
        refreshCartAsync();
        loadSavedCardsAsync();
    }

    private void setupUnavailableList() {
        unavailableList.setCellFactory(list -> new ListCell<>() {
            @Override
            protected void updateItem(CartService.UnavailableLine item, boolean empty) {
                super.updateItem(item, empty);
                if (empty || item == null) {
                    setGraphic(null);
                    return;
                }
                I18nManager i18n = services.i18n();
                Label text = new Label(i18n.text("cart.unavailable.line", nameOf(item),
                        String.valueOf(item.quantity()), i18n.message(item.reasonKey())));
                text.setWrapText(true);
                text.setMaxWidth(Double.MAX_VALUE);
                HBox.setHgrow(text, Priority.ALWAYS);
                Button remove = new Button(i18n.text("action.remove"));
                remove.getStyleClass().add("secondary-button");
                remove.setMinWidth(javafx.scene.layout.Region.USE_PREF_SIZE);
                remove.setDisable(mutating || checkingOut);
                remove.setOnAction(e -> removeLineAsync(item.productId(), nameOf(item)));
                HBox row = new HBox(8, text, remove);
                row.setAlignment(Pos.CENTER_LEFT);
                setPrefWidth(0);
                setGraphic(row);
            }
        });
    }

    private String nameOf(CartService.UnavailableLine line) {
        return line.productName().isBlank()
                ? services.i18n().text("cart.unavailable.unknown", String.valueOf(line.productId()))
                : line.productName();
    }

    private void updateControls() {
        boolean blocked = lastPreview != null && !lastPreview.unavailableLines().isEmpty();
        checkoutButton.setDisable(checkingOut || blocked || displayedQuote == null || displayedQuote.lines().isEmpty());
        boolean noLine = cartTable.getSelectionModel().getSelectedItem() == null || mutating || checkingOut;
        decreaseQtyButton.setDisable(noLine);
        increaseQtyButton.setDisable(noLine);
        removeItemButton.setDisable(noLine);
        unavailableList.refresh();
    }

    private void setupTable() {
        productColumn.setCellValueFactory(d -> {
            PricingService.PricedLine line = d.getValue();
            String label = line.productName() + (line.lowStockDoubled() ? " [2x!]" : "");
            return new SimpleStringProperty(label);
        });
        qtyColumn.setCellValueFactory(d -> new SimpleStringProperty(String.valueOf(d.getValue().quantity())));
        unitPriceColumn.setCellValueFactory(d -> new SimpleStringProperty(
                d.getValue().effectiveUnitPrice().setScale(2, RoundingMode.HALF_UP).toPlainString()));
        campaignColumn.setCellValueFactory(d -> new SimpleStringProperty(
                d.getValue().campaignDiscount().setScale(2, RoundingMode.HALF_UP).toPlainString()));
        vatColumn.setCellValueFactory(d -> new SimpleStringProperty(
                d.getValue().vatAmount().setScale(2, RoundingMode.HALF_UP).toPlainString()));
        lineTotalColumn.setCellValueFactory(d -> new SimpleStringProperty(
                d.getValue().lineTotal().setScale(2, RoundingMode.HALF_UP).toPlainString()));

        cartTable.getSelectionModel().selectedItemProperty().addListener((obs, o, n) -> updateControls());
    }

    private void refreshCartAsync() {
        if (services == null || services.sessionContext().currentUser().isEmpty()) {
            return;
        }
        if (services.cartService().isEmpty()) {
            cartTable.getItems().clear();
            status.error(() -> services.i18n().text("auth.error.db_unavailable"));
            return;
        }
        SessionUser user = services.sessionContext().currentUser().get();
        long ticket = ++previewRequest;
        Integer couponId = couponComboBox.getValue() == null ? null : couponComboBox.getValue().couponId();
        long gen = services.sessionContext().sessionGeneration();

        services.asyncRunner().runForSession(
                gen,
                services.sessionContext()::sessionGeneration,
                () -> services.cartService().get().previewCart(user.id(), couponId),
                preview -> {
                    if (ticket != previewRequest) {
                        return;
                    }
                    if (loadFailed) {
                        loadFailed = false;
                        status.clear();
                    }
                    renderPreview(preview);
                },
                error -> {
                    if (ticket != previewRequest) {
                        return;
                    }
                    loadFailed = true;
                    displayedQuote = null;
                    updateControls();
                    status.error(() -> services.i18n().errorText(error));
                    if ("msg.cart.coupon_unavailable".equals(error.getMessage())) {
                        couponComboBox.setValue(null);
                    }
                }
        );
    }

    private void mutateQuantityAsync(int productId, String productName, int newQty) {
        if (mutating || services.cartService().isEmpty() || services.sessionContext().currentUser().isEmpty()) {
            return;
        }
        SessionUser user = services.sessionContext().currentUser().get();
        CartService cartService = services.cartService().get();
        long gen = services.sessionContext().sessionGeneration();
        mutating = true;
        updateControls();

        services.asyncRunner().runForSession(
                gen,
                services.sessionContext()::sessionGeneration,
                () -> cartService.updateQuantity(user.id(), productId, newQty),
                outcome -> {
                    mutating = false;
                    status.clear();
                    updateControls();
                    refreshCartAsync();
                    recordCartUndo(user.id(), productId, "undo.action.cart_update", productName,
                            outcome.previousQuantity(), outcome.newQuantity());
                },
                error -> mutationFailed(error)
        );
    }

    private void mutationFailed(Throwable error) {
        mutating = false;
        updateControls();
        status.error(() -> services.i18n().errorText(error));
    }

    private void removeLineAsync(int productId, String productName) {
        if (mutating || services.cartService().isEmpty() || services.sessionContext().currentUser().isEmpty()) {
            return;
        }
        SessionUser user = services.sessionContext().currentUser().get();
        CartService cartService = services.cartService().get();
        long gen = services.sessionContext().sessionGeneration();
        mutating = true;
        updateControls();

        services.asyncRunner().runForSession(
                gen,
                services.sessionContext()::sessionGeneration,
                () -> cartService.removeItem(user.id(), productId),
                outcome -> {
                    mutating = false;
                    status.clear();
                    updateControls();
                    refreshCartAsync();
                    recordCartUndo(user.id(), productId, "undo.action.cart_remove", productName,
                            outcome.previousQuantity(), 0);
                },
                error -> mutationFailed(error)
        );
    }

    private void recordCartUndo(int userId,
                                int productId,
                                String actionKey,
                                String productName,
                                int restoreQty,
                                int expectedCurrentQty) {
        String commandId = UUID.randomUUID().toString();
        Instant now = services.clock().nowInstant();
        CartService cartService = services.cartService().orElseThrow();
        services.sessionContext().undoManager().record(new UndoableCommand() {
            @Override
            public String id() {
                return commandId;
            }

            @Override
            public int ownerUserId() {
                return userId;
            }

            @Override
            public String descriptionKey() {
                return actionKey;
            }

            @Override
            public Object[] descriptionArgs() {
                return new Object[]{productName};
            }

            @Override
            public Instant executedAt() {
                return now;
            }

            @Override
            public UndoResult undo() {
                return cartService.undoCartChange(userId, productId, restoreQty, expectedCurrentQty);
            }
        });
    }

    private void renderPreview(CartService.CartPreview preview) {
        lastPreview = preview;
        PricingService.DetailedPriceSummary s = preview.summary();
        displayedQuote = s;
        PricingService.PricedLine current = cartTable.getSelectionModel().getSelectedItem();
        cartTable.getItems().setAll(s.lines());
        if (current != null) {
            s.lines().stream().filter(l -> l.productId() == current.productId()).findFirst()
                    .ifPresent(l -> cartTable.getSelectionModel().select(l));
        }
        boolean blocked = !preview.unavailableLines().isEmpty();
        unavailableList.getItems().setAll(preview.unavailableLines());
        unavailableBox.setVisible(blocked);
        unavailableBox.setManaged(blocked);

        I18nManager i18n = services.i18n();
        CouponOption none = new CouponOption(null, i18n.text("cart.coupon.none"));
        bindingCoupons = true;
        try {
            couponComboBox.getItems().setAll(none);
        for (Coupon c : preview.availableCoupons()) {
            String suffix = c.type() == Coupon.Type.PERCENTAGE ? "%" : " TL";
            couponComboBox.getItems().add(new CouponOption(c.id(), "#" + c.id() + " (" + c.value() + suffix + ")"));
        }

            couponComboBox.setValue(couponComboBox.getItems().stream()
                    .filter(option -> Objects.equals(option.couponId(), preview.selectedCouponId()))
                    .findFirst().orElse(none));
        } finally {
            bindingCoupons = false;
        }

        itemsTotalLabel.setText(i18n.text("cart.summary.items", s.itemsTotal().toPlainString()));
        campaignDiscountLabel.setText(i18n.text("cart.summary.campaign", s.totalCampaignDiscount().toPlainString()));
        loyaltyDiscountLabel.setText(i18n.text("cart.summary.loyalty",
                i18n.text("pricing.loyalty." + s.loyaltyTier().name().toLowerCase(java.util.Locale.ROOT)),
                s.loyaltyDiscount().toPlainString()));
        couponDiscountLabel.setText(i18n.text("cart.summary.coupon", s.couponDiscount().toPlainString()));
        shippingLabel.setText(i18n.text("cart.summary.shipping",
                s.shippingFee().toPlainString(),
                services.appConfig().pricingPolicy().freeShippingThreshold().toPlainString()));
        grandTotalLabel.setText(i18n.text("cart.summary.total", s.total().toPlainString()));
        updateControls();
    }

    /**
     * Completes an idempotent atomic multi-seller checkout using Wallet or Saved Card.
     *
     * @param event action event
     */
    @FXML
    public void onCompleteCheckout(ActionEvent event) {
        if (services == null || checkingOut) {
            return;
        }
        if (services.orderFulfillmentService().isEmpty()) {
            status.error(() -> services.i18n().text("error.db_unavailable"));
            return;
        }
        SessionUser user = services.sessionContext().currentUser().orElse(null);
        if (user == null) {
            return;
        }
        OrderFulfillmentService.PaymentMethod method = paymentMethodCombo == null
                ? OrderFulfillmentService.PaymentMethod.WALLET
                : paymentMethodCombo.getSelectionModel().getSelectedItem();
        Integer cardId = null;
        if (method == OrderFulfillmentService.PaymentMethod.CREDIT_CARD) {
            WalletController.CardOption cardOpt = savedCardCombo == null
                    ? null : savedCardCombo.getSelectionModel().getSelectedItem();
            if (cardOpt == null) {
                status.error(() -> services.i18n().text("wallet.error.select_card"));
                return;
            }
            cardId = cardOpt.card().id();
        }
        CouponOption couponOpt = couponComboBox == null ? null : couponComboBox.getSelectionModel().getSelectedItem();
        Integer couponId = couponOpt == null ? null : couponOpt.couponId();
        var quote = displayedQuote;
        if (quote == null || quote.lines().isEmpty()) {
            refreshCartAsync();
            return;
        }
        checkingOut = true;
        updateControls();
        String key = pendingIdempotencyKey;

        OrderFulfillmentService orderService = services.orderFulfillmentService().get();
        long gen = services.sessionContext().sessionGeneration();
        OrderFulfillmentService.CheckoutRequest req = new OrderFulfillmentService.CheckoutRequest(
                user.id(), method, cardId, null, couponId, key);

        services.asyncRunner().runForSession(gen, services.sessionContext()::sessionGeneration,
                () -> orderService.checkout(req, quote),
                outcome -> {
                    checkingOut = false;
                    displayedQuote = null;
                    pendingIdempotencyKey = UUID.randomUUID().toString();
                    showCheckoutSuccess(outcome, "cart.invoice.creating", "");
                    recordCheckoutUndo(user.id(), outcome, orderService);
                    updateControls();
                    refreshCartAsync();
                    loadSavedCardsAsync();
                    exportInvoice(user, outcome, orderService);
                },
                error -> {
                    checkingOut = false;
                    updateControls();
                    status.error(() -> services.i18n().errorText(error));
                    if ("cart.quote_changed".equals(error.getMessage())) {
                        displayedQuote = null;
                        refreshCartAsync();
                    }
                });
    }

    private void showCheckoutSuccess(OrderFulfillmentService.CheckoutOutcome outcome,
                                     String invoiceKey, String path) {
        status.success(() -> services.i18n().text("cart.checkout.success",
                outcome.invoiceNumber(), outcome.grandTotal())
                + "\n" + services.i18n().text(invoiceKey, path));
    }

    /** Writes the invoice PDF after payment; a failure here never undoes or repeats the payment. */
    private void exportInvoice(SessionUser user,
                               OrderFulfillmentService.CheckoutOutcome outcome,
                               OrderFulfillmentService orderService) {
        var ctx = services.sessionContext();
        services.asyncRunner().runForSession(ctx.sessionGeneration(), ctx::sessionGeneration,
                () -> InvoicePdfExporter.export(
                        orderService.getInvoiceForDownload(user.id(), user.role(), outcome.orderId()),
                        InvoiceFiles.directory()),
                file -> showCheckoutSuccess(outcome, "cart.invoice.saved", file.toString()),
                error -> showCheckoutSuccess(outcome, "cart.invoice.failed", ""));
    }

    private void updateCardComboVisibility() {
        if (savedCardCombo == null || paymentMethodCombo == null) {
            return;
        }
        boolean isCard = paymentMethodCombo.getSelectionModel().getSelectedItem()
                == OrderFulfillmentService.PaymentMethod.CREDIT_CARD;
        savedCardCombo.setDisable(!isCard);
    }

    private void loadSavedCardsAsync() {
        if (services == null || savedCardCombo == null || services.walletCardService().isEmpty()) {
            return;
        }
        SessionUser user = services.sessionContext().currentUser().orElse(null);
        if (user == null) {
            return;
        }
        WalletCardService walletService = services.walletCardService().get();
        long gen = services.sessionContext().sessionGeneration();
        services.asyncRunner().runForSession(gen, services.sessionContext()::sessionGeneration,
                () -> walletService.listActiveCards(user.id()),
                cards -> {
                    savedCardCombo.getItems().setAll(cards.stream().map(WalletController.CardOption::new).toList());
                    if (!cards.isEmpty()) {
                        savedCardCombo.getSelectionModel().selectFirst();
                    }
                },
                err -> {
                });
    }

    /** Returns the undo command ID of an order's checkout, shared with the orders screen. */
    static String checkoutCommandId(int orderId) {
        return "checkout-" + orderId;
    }

    private void recordCheckoutUndo(int userId,
                                    OrderFulfillmentService.CheckoutOutcome outcome,
                                    OrderFulfillmentService orderService) {
        String commandId = checkoutCommandId(outcome.orderId());
        Instant now = services.clock().nowInstant();
        services.sessionContext().undoManager().record(new UndoableCommand() {
            @Override
            public String id() {
                return commandId;
            }

            @Override
            public int ownerUserId() {
                return userId;
            }

            @Override
            public String descriptionKey() {
                return "undo.action.checkout";
            }

            @Override
            public Object[] descriptionArgs() {
                return new Object[]{"#" + outcome.orderId()};
            }

            @Override
            public Instant executedAt() {
                return now;
            }

            @Override
            public boolean requiresConfirmation() {
                return true;
            }

            @Override
            public UndoResult undo() {
                try {
                    return orderService.undoCheckout(userId, outcome.orderId(), outcome.orderVersion());
                } catch (Exception ex) {
                    return UndoResult.failed("undo.failed", "");
                }
            }
        });
    }

    private void relocalize() {
        applyLocalizedText();
        status.relocalize();
        if (lastPreview != null && displayedQuote != null) {
            renderPreview(lastPreview);
        }
        cartTable.refresh();
        unavailableList.refresh();
    }

    private void applyLocalizedText() {
        if (services == null) {
            return;
        }
        I18nManager i18n = services.i18n();
        headingLabel.setText(i18n.text("cart.heading"));
        retryButton.setText(i18n.text("action.retry"));
        productColumn.setText(i18n.text("cart.col.product"));
        qtyColumn.setText(i18n.text("cart.col.qty"));
        unitPriceColumn.setText(i18n.text("cart.col.unit"));
        campaignColumn.setText(i18n.text("cart.col.campaign"));
        vatColumn.setText(i18n.text("cart.col.vat"));
        lineTotalColumn.setText(i18n.text("cart.col.total"));
        removeItemButton.setText(i18n.text("action.remove"));
        summaryHeadingLabel.setText(i18n.text("cart.summary.heading"));
        cartTable.setPlaceholder(new Label(i18n.text("cart.empty")));
        unavailableTitleLabel.setText(i18n.text("cart.unavailable.title"));
    }
}
