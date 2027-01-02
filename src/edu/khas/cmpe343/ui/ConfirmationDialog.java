package edu.khas.cmpe343.ui;

import edu.khas.cmpe343.undo.UndoEntry;
import javafx.scene.control.Alert;
import javafx.scene.control.Button;
import javafx.scene.control.ButtonBar;
import javafx.scene.control.ButtonType;
import javafx.scene.control.Dialog;
import javafx.stage.Window;

import java.util.Objects;
import java.util.Optional;

/**
 * Displays localized TR/EN confirmation dialogs styled with the active application theme.
 *
 * <p>Closing the dialog via the window close button, Escape key or Cancel button always
 * returns {@code false} so neither database state nor undo history is modified.</p>
 */
public final class ConfirmationDialog {

    private ConfirmationDialog() {
    }

    /**
     * Prompts the user to confirm or reject undoing a confirmation-gated action (such as an
     * account setting change).
     *
     * @param owner parent window for modality, or null
     * @param i18n active localization manager
     * @param themeManager active theme manager
     * @param entry undo entry requiring confirmation
     * @return true only if the user explicitly clicks Confirm; false on Cancel or close
     */
    public static boolean confirmUndo(Window owner,
                                      I18nManager i18n,
                                      ThemeManager themeManager,
                                      UndoEntry entry) {
        Objects.requireNonNull(entry, "entry");
        String actionText = i18n.text(entry.descriptionKey(), entry.descriptionArgs());
        return confirm(owner, i18n, themeManager, i18n.text("undo.confirm.title"),
                i18n.text("undo.confirm.header"), i18n.text("undo.confirm.body", actionText));
    }

    /**
     * Asks a themed, localized yes/no question.
     *
     * @return true only if the user explicitly clicks Confirm
     */
    static boolean confirm(Window owner, I18nManager i18n, ThemeManager themeManager,
                           String title, String header, String body) {
        Alert alert = new Alert(Alert.AlertType.CONFIRMATION);
        alert.setTitle(title);
        alert.setHeaderText(header);
        alert.setContentText(body);
        ButtonType confirmButton = new ButtonType(
                i18n.text("action.confirm"), ButtonBar.ButtonData.OK_DONE);
        ButtonType cancelButton = new ButtonType(
                i18n.text("action.cancel"), ButtonBar.ButtonData.CANCEL_CLOSE);
        alert.getButtonTypes().setAll(confirmButton, cancelButton);
        prepare(alert, owner, themeManager);

        Optional<ButtonType> choice = alert.showAndWait();
        return choice.isPresent() && choice.get() == confirmButton;
    }

    /** Gives a dialog its owner window and the active theme. */
    static void prepare(Dialog<?> dialog, Window owner, ThemeManager themeManager) {
        if (owner != null) {
            dialog.initOwner(owner);
        }
        if (dialog.getDialogPane().getScene() != null) {
            themeManager.applyTo(dialog.getDialogPane().getScene());
        } else {
            dialog.getDialogPane().getStylesheets().setAll(
                    ConfirmationDialog.class.getResource(ThemeManager.BASE_STYLESHEET).toExternalForm(),
                    ConfirmationDialog.class.getResource(themeManager.currentTheme().stylesheetPath()).toExternalForm()
            );
        }
    }

    /** Sets localized texts on the OK and Cancel buttons of a standard input or choice dialog. */
    static void localizeButtons(Dialog<?> dialog, I18nManager i18n) {
        if (dialog.getDialogPane().lookupButton(ButtonType.OK) instanceof Button ok) {
            ok.setText(i18n.text("action.confirm"));
        }
        if (dialog.getDialogPane().lookupButton(ButtonType.CANCEL) instanceof Button cancel) {
            cancel.setText(i18n.text("action.cancel"));
        }
    }
}
