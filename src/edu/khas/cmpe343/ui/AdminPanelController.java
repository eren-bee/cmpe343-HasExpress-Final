package edu.khas.cmpe343.ui;

import edu.khas.cmpe343.account.SessionUser;
import edu.khas.cmpe343.admin.AdminOperationsService;
import edu.khas.cmpe343.checkout.Coupon;
import edu.khas.cmpe343.checkout.PricingService;
import edu.khas.cmpe343.undo.SessionUndoManager;
import edu.khas.cmpe343.undo.UndoResult;
import edu.khas.cmpe343.undo.UndoableCommand;
import javafx.beans.property.SimpleStringProperty;
import javafx.collections.FXCollections;
import javafx.event.ActionEvent;
import javafx.fxml.FXML;
import javafx.scene.control.Button;
import javafx.scene.control.ComboBox;
import javafx.scene.control.Label;
import javafx.scene.control.PasswordField;
import javafx.scene.control.TableColumn;
import javafx.scene.control.TableView;
import javafx.scene.control.TextField;

import java.math.BigDecimal;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.format.DateTimeFormatter;
import java.time.format.ResolverStyle;
import java.util.List;
import java.util.Objects;
import java.util.UUID;

/**
 * JavaFX controller for the Admin console: seller approvals, carrier creation, user/product
 * oversight, complaint moderation, user ban/unban, scheduled campaigns, and compensating Undo.
 */
public final class AdminPanelController implements DisposableView, Refreshable {

    private static final DateTimeFormatter DATE_TIME =
            DateTimeFormatter.ofPattern("uuuu-MM-dd HH:mm").withResolverStyle(ResolverStyle.STRICT);

    @FXML
    private Label statusLabel;
    @FXML
    private TableView<AdminOperationsService.AdminUserRow> pendingSellersTable;
    @FXML
    private TableColumn<AdminOperationsService.AdminUserRow, String> pendUserCol;
    @FXML
    private TableColumn<AdminOperationsService.AdminUserRow, String> pendNameCol;
    @FXML
    private TableColumn<AdminOperationsService.AdminUserRow, String> pendStoreCol;
    @FXML
    private TableColumn<AdminOperationsService.AdminUserRow, String> pendStatusCol;

    @FXML
    private TextField banReasonField;
    @FXML
    private TableView<AdminOperationsService.AdminUserRow> usersTable;
    @FXML
    private TableColumn<AdminOperationsService.AdminUserRow, String> uUsernameCol;
    @FXML
    private TableColumn<AdminOperationsService.AdminUserRow, String> uFullNameCol;
    @FXML
    private TableColumn<AdminOperationsService.AdminUserRow, String> uRoleCol;
    @FXML
    private TableColumn<AdminOperationsService.AdminUserRow, String> uBannedCol;
    @FXML
    private TextField carrierUserField;
    @FXML
    private PasswordField carrierPassField;
    @FXML
    private TextField carrierNameField;
    @FXML
    private TextField carrierSurnameField;

    @FXML
    private TableView<AdminOperationsService.AdminProductRow> productsTable;
    @FXML
    private TableColumn<AdminOperationsService.AdminProductRow, String> pNameCol;
    @FXML
    private TableColumn<AdminOperationsService.AdminProductRow, String> pSellerCol;
    @FXML
    private TableColumn<AdminOperationsService.AdminProductRow, String> pCatCol;
    @FXML
    private TableColumn<AdminOperationsService.AdminProductRow, String> pPriceCol;
    @FXML
    private TableColumn<AdminOperationsService.AdminProductRow, String> pStockCol;

    @FXML
    private TextField reportNoteField;
    @FXML
    private TableView<AdminOperationsService.UserReportRow> reportsTable;
    @FXML
    private TableColumn<AdminOperationsService.UserReportRow, String> rReporterCol;
    @FXML
    private TableColumn<AdminOperationsService.UserReportRow, String> rReportedCol;
    @FXML
    private TableColumn<AdminOperationsService.UserReportRow, String> rReasonCol;
    @FXML
    private TableColumn<AdminOperationsService.UserReportRow, String> rStatusCol;

    @FXML
    private TextField campNameField;
    @FXML
    private ComboBox<PricingService.CampaignTargetType> campTargetCombo;
    @FXML
    private ComboBox<Coupon.Type> campTypeCombo;
    @FXML
    private TextField campValueField;
    @FXML
    private TextField campHoursField;
    @FXML private TextField campStartField;
    @FXML private ComboBox<edu.khas.cmpe343.product.Product.Category> campCategory;
    @FXML private TextField campProductId;
    @FXML
    private TableView<AdminOperationsService.AdminCampaignRow> campaignsTable;
    @FXML
    private TableColumn<AdminOperationsService.AdminCampaignRow, String> cNameCol;
    @FXML
    private TableColumn<AdminOperationsService.AdminCampaignRow, String> cScopeCol;
    @FXML
    private TableColumn<AdminOperationsService.AdminCampaignRow, String> cDiscountCol;
    @FXML
    private TableColumn<AdminOperationsService.AdminCampaignRow, String> cWindowCol;
    @FXML
    private TableColumn<AdminOperationsService.AdminCampaignRow, String> cActiveCol;

    @FXML
    private TextField campEndField;
    @FXML
    private Label campaignFormModeLabel;
    @FXML
    private Button createCampaignButton;
    @FXML
    private Button saveCampaignButton;
    @FXML
    private Button cancelCampaignEditButton;
    @FXML
    private Button editCampaignButton;
    @FXML
    private Button deactivateCampaignButton;

    private AppServices services;
    private StatusText status;
    private AdminOperationsService.AdminCampaignRow editing;
    private boolean busy;
    private boolean loading;
    private long loadTicket;

    private final java.util.function.Consumer<AppLocale> localeListener = locale -> relocalize();

    /** Creates the admin controller instantiated by {@link javafx.fxml.FXMLLoader}. */
    public AdminPanelController() {
    }

    /**
     * Initializes tables and campaign selector defaults.
     */
    @FXML
    public void initialize() {
        pendUserCol.setCellValueFactory(d -> new SimpleStringProperty(d.getValue().username()));
        pendNameCol.setCellValueFactory(d -> new SimpleStringProperty(d.getValue().fullName()));
        pendStoreCol.setCellValueFactory(d -> new SimpleStringProperty(
                d.getValue().storeName() == null ? "-" : d.getValue().storeName()));
        pendStatusCol.setCellValueFactory(d -> new SimpleStringProperty(services.displayValue(d.getValue().sellerStatus())));

        uUsernameCol.setCellValueFactory(d -> new SimpleStringProperty(d.getValue().username()));
        uFullNameCol.setCellValueFactory(d -> new SimpleStringProperty(d.getValue().fullName()));
        uRoleCol.setCellValueFactory(d -> new SimpleStringProperty(services.displayValue(d.getValue().role().name())));
        uBannedCol.setCellValueFactory(d -> new SimpleStringProperty(
                services.displayValue(d.getValue().banned() ? "BANNED" : "ACTIVE")));

        pNameCol.setCellValueFactory(d -> new SimpleStringProperty(d.getValue().name()));
        pSellerCol.setCellValueFactory(d -> new SimpleStringProperty(d.getValue().sellerName()));
        pCatCol.setCellValueFactory(d -> new SimpleStringProperty(services.displayValue(d.getValue().category().name())));
        pPriceCol.setCellValueFactory(d -> new SimpleStringProperty(d.getValue().basePrice() + " TL"));
        pStockCol.setCellValueFactory(d -> new SimpleStringProperty(String.valueOf(d.getValue().stock())));

        rReporterCol.setCellValueFactory(d -> new SimpleStringProperty(d.getValue().reporterName()));
        rReportedCol.setCellValueFactory(d -> new SimpleStringProperty(d.getValue().reportedName()));
        rReasonCol.setCellValueFactory(d -> new SimpleStringProperty(d.getValue().reason()));
        rStatusCol.setCellValueFactory(d -> new SimpleStringProperty(services.displayValue(d.getValue().status())));

        cNameCol.setCellValueFactory(d -> new SimpleStringProperty(d.getValue().campaign().name()));
        cScopeCol.setCellValueFactory(d -> new SimpleStringProperty(services.displayValue(d.getValue().campaign().targetType().name())));
        cDiscountCol.setCellValueFactory(d -> new SimpleStringProperty(
                d.getValue().campaign().discountValue()
                        + (d.getValue().campaign().discountType() == Coupon.Type.PERCENTAGE ? "%" : " TL")));
        cWindowCol.setCellValueFactory(d -> new SimpleStringProperty(
                DATE_TIME.format(d.getValue().campaign().startsAt()) + " -> "
                        + DATE_TIME.format(d.getValue().campaign().endsAt())));
        cActiveCol.setCellValueFactory(d -> new SimpleStringProperty(
                services.displayValue(d.getValue().campaign().active() ? "ACTIVE" : "OFF")));

        campTargetCombo.getItems().setAll(PricingService.CampaignTargetType.values());
        campCategory.getItems().setAll(edu.khas.cmpe343.product.Product.Category.values());
        campCategory.getSelectionModel().selectFirst();
        campCategory.disableProperty().bind(campTargetCombo.valueProperty().isNotEqualTo(PricingService.CampaignTargetType.CATEGORY));
        campProductId.disableProperty().bind(campTargetCombo.valueProperty().isNotEqualTo(PricingService.CampaignTargetType.PRODUCT));
        campTargetCombo.getSelectionModel().select(PricingService.CampaignTargetType.ALL);
        campTypeCombo.getItems().setAll(Coupon.Type.PERCENTAGE, Coupon.Type.FIXED);
        campTypeCombo.getSelectionModel().select(Coupon.Type.PERCENTAGE);
    }

    /**
     * Binds shared services and loads admin datasets.
     *
     * @param services shared service registry
     */
    public void bind(AppServices services) {
        this.services = Objects.requireNonNull(services, "services");
        this.status = new StatusText(statusLabel);
        services.i18n().addLocaleListener(localeListener);
        relocalize();
        reloadAsync();
    }

    @Override
    public void reload() {
        reloadAsync();
    }

    @Override
    public void dispose() {
        if (services != null) {
            services.i18n().removeLocaleListener(localeListener);
        }
    }

    private void relocalize() {
        I18nManager i18n = services.i18n();
        editCampaignButton.setText(i18n.text("admin.action.edit_camp"));
        saveCampaignButton.setText(i18n.text("admin.action.save_camp"));
        cancelCampaignEditButton.setText(i18n.text("action.cancel"));
        campEndField.setPromptText(i18n.text("camp.end"));
        showCampaignMode();
        updatePlaceholders();
        status.relocalize();
        pendingSellersTable.refresh();
        usersTable.refresh();
        productsTable.refresh();
        reportsTable.refresh();
        campaignsTable.refresh();
    }

    private void updatePlaceholders() {
        String key = loading ? "common.loading" : "common.empty";
        for (TableView<?> table : List.of(pendingSellersTable, usersTable, productsTable,
                reportsTable, campaignsTable)) {
            table.setPlaceholder(new Label(services.i18n().text(key)));
        }
    }

    private void showCampaignMode() {
        I18nManager i18n = services.i18n();
        boolean edit = editing != null;
        if (!edit) {
            campaignFormModeLabel.setText(i18n.text("camp.mode.new"));
        } else {
            String text = i18n.text("camp.mode.edit", editing.campaign().name());
            if (!editing.campaign().active()) {
                text += " " + i18n.text("camp.mode.reopen");
            }
            campaignFormModeLabel.setText(text);
        }
        createCampaignButton.setVisible(!edit);
        createCampaignButton.setManaged(!edit);
        saveCampaignButton.setVisible(edit);
        saveCampaignButton.setManaged(edit);
        cancelCampaignEditButton.setVisible(edit);
        cancelCampaignEditButton.setManaged(edit);
    }

    private void setBusy(boolean value) {
        busy = value;
        createCampaignButton.setDisable(value);
        saveCampaignButton.setDisable(value);
        editCampaignButton.setDisable(value);
        deactivateCampaignButton.setDisable(value);
    }

    private void failed(Throwable error) {
        setBusy(false);
        status.show(() -> services.i18n().errorText(error));
    }

    /**
     * Reloads all admin tabs.
     *
     * @param event action event
     */
    @FXML
    public void onRefresh(ActionEvent event) {
        reloadAsync();
    }

    /**
     * Approves the selected seller application and registers compensating Undo.
     *
     * @param event action event
     */
    @FXML
    public void onApproveSeller(ActionEvent event) {
        decideSeller(true);
    }

    /**
     * Rejects the selected seller application and registers compensating Undo.
     *
     * @param event action event
     */
    @FXML
    public void onRejectSeller(ActionEvent event) {
        decideSeller(false);
    }

    private void decideSeller(boolean approve) {
        if (services == null || services.adminOperationsService().isEmpty()) {
            showDbUnavailable();
            return;
        }
        AdminOperationsService.AdminUserRow row = pendingSellersTable.getSelectionModel().getSelectedItem();
        SessionUser admin = services.sessionContext().currentUser().orElse(null);
        if (busy || row == null || admin == null) {
            return;
        }
        AdminOperationsService svc = services.adminOperationsService().get();
        long gen = services.sessionContext().sessionGeneration();
        setBusy(true);
        services.asyncRunner().runForSession(gen, services.sessionContext()::sessionGeneration,
                () -> svc.decideSellerApplication(admin.id(), row.id(), approve, row.version()),
                newVer -> {
                    setBusy(false);
                    status.show(() -> services.i18n().text("admin.seller.updated", row.username()));
                    recordUndo(admin.id(), "undo.action.admin_seller", new Object[]{row.username()},
                            "user:" + row.id(), newVer,
                            expected -> svc.undoSellerDecision(admin.id(), row.id(), expected));
                    reloadAsync();
                },
                this::failed);
    }

    /**
     * Bans the selected user and registers compensating Undo.
     *
     * @param event action event
     */
    @FXML
    public void onBanUser(ActionEvent event) {
        toggleBan(true);
    }

    /**
     * Unbans the selected user and registers compensating Undo.
     *
     * @param event action event
     */
    @FXML
    public void onUnbanUser(ActionEvent event) {
        toggleBan(false);
    }

    private void toggleBan(boolean ban) {
        if (services == null || services.adminOperationsService().isEmpty()) {
            showDbUnavailable();
            return;
        }
        AdminOperationsService.AdminUserRow row = usersTable.getSelectionModel().getSelectedItem();
        SessionUser admin = services.sessionContext().currentUser().orElse(null);
        if (busy || row == null || admin == null) {
            return;
        }
        AdminOperationsService svc = services.adminOperationsService().get();
        String reason = banReasonField.getText();
        long gen = services.sessionContext().sessionGeneration();
        setBusy(true);
        services.asyncRunner().runForSession(gen, services.sessionContext()::sessionGeneration,
                () -> svc.setUserBanStatus(admin.id(), row.id(), ban, reason, row.version()),
                newVer -> {
                    setBusy(false);
                    banReasonField.clear();
                    status.show(() -> services.i18n().text("admin.user.updated", row.username()));
                    recordUndo(admin.id(), "undo.action.admin_ban", new Object[]{row.username()},
                            "user:" + row.id(), newVer,
                            expected -> svc.undoBanToggle(admin.id(), row.id(), row.banned(), expected));
                    reloadAsync();
                },
                this::failed);
    }

    /**
     * Provisions a new Carrier account.
     *
     * @param event action event
     */
    @FXML
    public void onCreateCarrier(ActionEvent event) {
        if (services == null || services.adminOperationsService().isEmpty()) {
            showDbUnavailable();
            return;
        }
        SessionUser admin = services.sessionContext().currentUser().orElse(null);
        if (busy || admin == null) {
            return;
        }
        String uname = carrierUserField.getText();
        char[] pass = carrierPassField.getText() == null ? new char[0] : carrierPassField.getText().toCharArray();
        String name = carrierNameField.getText();
        String surname = carrierSurnameField.getText();
        AdminOperationsService svc = services.adminOperationsService().get();
        long gen = services.sessionContext().sessionGeneration();
        setBusy(true);
        services.asyncRunner().runForSession(gen, services.sessionContext()::sessionGeneration,
                () -> svc.createCarrierAccount(admin.id(), uname, pass, name, surname, null),
                id -> {
                    setBusy(false);
                    carrierUserField.clear();
                    recordUndo(admin.id(), "reverse.CREATE_CARRIER", new Object[]{String.valueOf(id)},
                            "user:" + id, 0,
                            expected -> svc.reverseAction(admin.id(), "CREATE_CARRIER", id, expected));
                    carrierPassField.clear();
                    carrierNameField.clear();
                    carrierSurnameField.clear();
                    status.show(() -> services.i18n().text("admin.carrier.created", uname));
                    reloadAsync();
                },
                this::failed);
    }

    /**
     * Resolves selected report as ACTION_TAKEN.
     *
     * @param event action event
     */
    @FXML
    public void onResolveActionTaken(ActionEvent event) {
        resolveSelectedReport("ACTION_TAKEN");
    }

    /**
     * Dismisses selected report.
     *
     * @param event action event
     */
    @FXML
    public void onDismissReport(ActionEvent event) {
        resolveSelectedReport("DISMISSED");
    }

    private void resolveSelectedReport(String status) {
        if (services == null || services.adminOperationsService().isEmpty()) {
            showDbUnavailable();
            return;
        }
        AdminOperationsService.UserReportRow row = reportsTable.getSelectionModel().getSelectedItem();
        SessionUser admin = services.sessionContext().currentUser().orElse(null);
        if (busy || row == null || admin == null) {
            return;
        }
        AdminOperationsService svc = services.adminOperationsService().get();
        String note = reportNoteField.getText();
        long gen = services.sessionContext().sessionGeneration();
        setBusy(true);
        services.asyncRunner().runForSession(gen, services.sessionContext()::sessionGeneration,
                () -> svc.resolveReport(admin.id(), row.id(), status, note, row.version()),
                newVer -> {
                    setBusy(false);
                    reportNoteField.clear();
                    recordUndo(admin.id(), "reverse.RESOLVE_REPORT", new Object[]{String.valueOf(row.id())},
                            "report:" + row.id(), newVer,
                            expected -> svc.reverseAction(admin.id(), "RESOLVE_REPORT", row.id(), expected));
                    this.status.show(() -> services.i18n().text("admin.report.resolved", services.displayValue(status)));
                    reloadAsync();
                },
                this::failed);
    }

    /** Values typed into the campaign form. */
    private record CampaignForm(String name, PricingService.CampaignTargetType scope,
                                edu.khas.cmpe343.product.Product.Category category, Integer productId,
                                Coupon.Type type, BigDecimal value, LocalDateTime start, LocalDateTime end) {
    }

    /** Reads the form; an empty start means now and a filled end replaces the duration. */
    private CampaignForm readCampaignForm() {
        String name = campNameField.getText().trim();
        if (name.isEmpty()) {
            throw new IllegalArgumentException("camp.bad.name");
        }
        BigDecimal value;
        try {
            value = new BigDecimal(campValueField.getText().trim());
        } catch (NumberFormatException bad) {
            throw new IllegalArgumentException("camp.bad.value");
        }
        LocalDateTime start = readDateTime(campStartField);
        if (start == null) {
            start = services.clock().nowDateTime();
        }
        LocalDateTime end = readDateTime(campEndField);
        if (end == null) {
            long hours;
            try {
                hours = Long.parseLong(campHoursField.getText().trim());
            } catch (NumberFormatException bad) {
                throw new IllegalArgumentException("camp.bad.duration");
            }
            if (hours < 1 || hours > 87600) {
                throw new IllegalArgumentException("camp.bad.duration");
            }
            end = start.plusHours(hours);
        }
        if (!end.isAfter(start)) {
            throw new IllegalArgumentException("camp.bad.order");
        }
        PricingService.CampaignTargetType scope = campTargetCombo.getValue();
        Integer product = null;
        if (scope == PricingService.CampaignTargetType.PRODUCT) {
            try {
                product = Integer.valueOf(campProductId.getText().trim());
            } catch (NumberFormatException bad) {
                throw new IllegalArgumentException("camp.bad.product");
            }
        }
        return new CampaignForm(name, scope,
                scope == PricingService.CampaignTargetType.CATEGORY ? campCategory.getValue() : null,
                product, campTypeCombo.getValue(), value, start, end);
    }

    private LocalDateTime readDateTime(TextField field) {
        String text = field.getText().trim();
        if (text.isEmpty()) {
            return null;
        }
        try {
            return LocalDateTime.parse(text, DATE_TIME);
        } catch (java.time.format.DateTimeParseException bad) {
            throw new IllegalArgumentException("camp.bad.date");
        }
    }

    private void clearCampaignForm() {
        campNameField.clear();
        campStartField.clear();
        campEndField.clear();
        campValueField.clear();
        campHoursField.clear();
        campProductId.clear();
        campTargetCombo.setValue(PricingService.CampaignTargetType.ALL);
        campTypeCombo.setValue(Coupon.Type.PERCENTAGE);
    }

    /**
     * Creates a scheduled campaign from the form and records compensating Undo.
     *
     * @param event action event
     */
    @FXML
    public void onCreateCampaign(ActionEvent event) {
        if (services == null || services.adminOperationsService().isEmpty()) {
            showDbUnavailable();
            return;
        }
        SessionUser admin = services.sessionContext().currentUser().orElse(null);
        if (busy || admin == null) {
            return;
        }
        CampaignForm form;
        try {
            form = readCampaignForm();
        } catch (IllegalArgumentException bad) {
            status.show(() -> services.i18n().errorText(bad));
            return;
        }
        AdminOperationsService svc = services.adminOperationsService().get();
        long gen = services.sessionContext().sessionGeneration();
        setBusy(true);
        services.asyncRunner().runForSession(gen, services.sessionContext()::sessionGeneration,
                () -> svc.createCampaign(admin.id(), form.name(), form.scope(), form.category(),
                        form.productId(), form.type(), form.value(), form.start(), form.end()),
                id -> {
                    setBusy(false);
                    clearCampaignForm();
                    recordUndo(admin.id(), "reverse.CREATE_CAMPAIGN", new Object[]{String.valueOf(id)},
                            "campaign:" + id, 0,
                            expected -> svc.reverseAction(admin.id(), "CREATE_CAMPAIGN", id, expected));
                    status.show(() -> services.i18n().text("admin.camp.created"));
                    reloadAsync();
                },
                this::failed);
    }

    /**
     * Loads the selected campaign into the form for editing.
     *
     * @param event action event
     */
    @FXML
    public void onEditCampaign(ActionEvent event) {
        AdminOperationsService.AdminCampaignRow row = campaignsTable.getSelectionModel().getSelectedItem();
        if (row == null) {
            status.show(() -> services.i18n().text("camp.select"));
            return;
        }
        editing = row;
        PricingService.ScheduledCampaign campaign = row.campaign();
        clearCampaignForm();
        campNameField.setText(campaign.name());
        campTargetCombo.setValue(campaign.targetType());
        if (campaign.targetCategory() != null) {
            campCategory.setValue(campaign.targetCategory());
        }
        if (campaign.targetProductId() != null) {
            campProductId.setText(String.valueOf(campaign.targetProductId()));
        }
        campTypeCombo.setValue(campaign.discountType());
        campValueField.setText(campaign.discountValue().toPlainString());
        campStartField.setText(DATE_TIME.format(campaign.startsAt()));
        campEndField.setText(DATE_TIME.format(campaign.endsAt()));
        status.clear();
        showCampaignMode();
    }

    /**
     * Leaves edit mode without saving.
     *
     * @param event action event
     */
    @FXML
    public void onCancelCampaignEdit(ActionEvent event) {
        editing = null;
        clearCampaignForm();
        status.clear();
        showCampaignMode();
    }

    /**
     * Saves the edited campaign and records compensating Undo.
     *
     * @param event action event
     */
    @FXML
    public void onSaveCampaign(ActionEvent event) {
        if (services == null || services.adminOperationsService().isEmpty()) {
            showDbUnavailable();
            return;
        }
        SessionUser admin = services.sessionContext().currentUser().orElse(null);
        AdminOperationsService.AdminCampaignRow row = editing;
        if (busy || admin == null || row == null) {
            return;
        }
        CampaignForm form;
        try {
            form = readCampaignForm();
        } catch (IllegalArgumentException bad) {
            status.show(() -> services.i18n().errorText(bad));
            return;
        }
        AdminOperationsService svc = services.adminOperationsService().get();
        long gen = services.sessionContext().sessionGeneration();
        int id = row.campaign().id();
        setBusy(true);
        services.asyncRunner().runForSession(gen, services.sessionContext()::sessionGeneration,
                () -> svc.updateCampaign(admin.id(), id, form.name(), form.scope(), form.category(),
                        form.productId(), form.type(), form.value(), form.start(), form.end(), row.version()),
                outcome -> {
                    setBusy(false);
                    onCancelCampaignEdit(null);
                    recordUndo(admin.id(), "undo.action.admin_campaign_update", new Object[]{form.name()},
                            "campaign:" + id, outcome.newVersion(),
                            expected -> svc.undoUpdateCampaign(admin.id(), outcome.before(), expected));
                    status.show(() -> services.i18n().text("admin.camp.updated"));
                    reloadAsync();
                },
                this::failed);
    }

    /**
     * Deactivates the selected campaign and registers compensating Undo.
     *
     * @param event action event
     */
    @FXML
    public void onDeactivateCampaign(ActionEvent event) {
        if (services == null || services.adminOperationsService().isEmpty()) {
            showDbUnavailable();
            return;
        }
        AdminOperationsService.AdminCampaignRow row = campaignsTable.getSelectionModel().getSelectedItem();
        SessionUser admin = services.sessionContext().currentUser().orElse(null);
        if (busy || row == null || admin == null) {
            return;
        }
        AdminOperationsService svc = services.adminOperationsService().get();
        long gen = services.sessionContext().sessionGeneration();
        setBusy(true);
        services.asyncRunner().runForSession(gen, services.sessionContext()::sessionGeneration,
                () -> svc.deactivateCampaign(admin.id(), row.campaign().id(), row.version()),
                newVer -> {
                    setBusy(false);
                    if (editing != null && editing.campaign().id() == row.campaign().id()) {
                        onCancelCampaignEdit(null);
                    }
                    status.show(() -> services.i18n().text("admin.camp.deactivated"));
                    recordUndo(admin.id(), "undo.action.admin_campaign", new Object[]{row.campaign().name()},
                            "campaign:" + row.campaign().id(), newVer,
                            expected -> svc.undoDeactivateCampaign(admin.id(), row.campaign().id(), expected));
                    reloadAsync();
                },
                this::failed);
    }

    /**
     * Reloads all admin tables asynchronously.
     */
    public void reloadAsync() {
        if (services == null || services.adminOperationsService().isEmpty()) {
            showDbUnavailable();
            return;
        }
        SessionUser admin = services.sessionContext().currentUser().orElse(null);
        if (admin == null) {
            return;
        }
        AdminOperationsService svc = services.adminOperationsService().get();
        long gen = services.sessionContext().sessionGeneration();
        long ticket = ++loadTicket;
        loading = true;
        updatePlaceholders();
        services.asyncRunner().runForSession(gen, services.sessionContext()::sessionGeneration,
                () -> new AdminSnapshot(
                        svc.listPendingSellers(admin.id()),
                        svc.listAllUsers(admin.id()),
                        svc.listAllProducts(admin.id()),
                        svc.listReports(admin.id()),
                        svc.listAllCampaigns(admin.id())),
                snap -> {
                    if (ticket != loadTicket) {
                        return;
                    }
                    loading = false;
                    updatePlaceholders();
                    pendingSellersTable.setItems(FXCollections.observableArrayList(snap.pending()));
                    usersTable.setItems(FXCollections.observableArrayList(snap.users()));
                    productsTable.setItems(FXCollections.observableArrayList(snap.products()));
                    reportsTable.setItems(FXCollections.observableArrayList(snap.reports()));
                    campaignsTable.setItems(FXCollections.observableArrayList(snap.campaigns()));
                },
                err -> {
                    if (ticket != loadTicket) {
                        return;
                    }
                    loading = false;
                    updatePlaceholders();
                    status.show(() -> services.i18n().errorText(err));
                });
    }

    private void recordUndo(int adminId, String key, Object[] args, String entityKey, int recordedVersion,
                            SessionUndoManager.VersionedUndo action) {
        String id = UUID.randomUUID().toString();
        Instant now = services.clock().nowInstant();
        SessionUndoManager undoManager = services.sessionContext().undoManager();
        undoManager.record(new UndoableCommand() {
            @Override
            public String id() {
                return id;
            }

            @Override
            public int ownerUserId() {
                return adminId;
            }

            @Override
            public String descriptionKey() {
                return key;
            }

            @Override
            public Object[] descriptionArgs() {
                return args;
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
                return undoManager.undoVersioned(entityKey, recordedVersion, action);
            }
        });
    }

    private void showDbUnavailable() {
        if (services != null && status != null) {
            status.show(() -> services.i18n().text("error.db_unavailable"));
        }
    }

    private record AdminSnapshot(
            List<AdminOperationsService.AdminUserRow> pending,
            List<AdminOperationsService.AdminUserRow> users,
            List<AdminOperationsService.AdminProductRow> products,
            List<AdminOperationsService.UserReportRow> reports,
            List<AdminOperationsService.AdminCampaignRow> campaigns) {
    }
}
