pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import qs.config
import qs.services
import "../rows/"
import "../../../components/"

// Omarchy's bar widgets and the ones installed on top.
ColumnLayout {
    id: page

    spacing: Config.spacing * 3

    // Read Omarchy's catalogue when this tab is built (it used to run from the
    // page, which no longer builds the widgets until the tab is opened)
    Component.onCompleted: OmarchyBarWidgets.refresh()

    // ===================== OMARCHY'S OWN BAR =====================
    // The honest version of this tab. Omarchy's bar widgets are not QML Orvix
    // can draw: they import qs.Commons and qs.Ui and extend a BarWidget base
    // that live only inside Omarchy's shell tree ("module qs.Commons is not
    // installed" everywhere else). So this tab configures Omarchy's bar, and
    // says so, instead of pretending the widgets could appear in Orvix's.
    SettingsGroup {
        visible: OmarchyBarWidgets.available
        title: I18n.tr("Omarchy's own bar")

        InfoRow {
            label: I18n.tr("Where these live")
            value: I18n.tr("On Omarchy's bar, not Orvix's. Its widgets are built on Omarchy's own QML modules, so Orvix cannot draw them — but Omarchy's shell can run alongside Orvix and draw just that bar.")
        }

        InfoRow {
            label: I18n.tr("Right now")
            value: OmarchyService.shellRunning ? (OmarchyService.omarchyBarHidden ? I18n.tr("Omarchy's shell is running, its bar hidden — %1 widgets are on it", OmarchyBarWidgets.addedCount) : I18n.tr("Omarchy's shell is running with its bar showing — two bars", )) : I18n.tr("Omarchy's shell isn't running, so its bar is not on screen")
        }

        // One click to the thing the tab is about
        ToggleRow {
            label: I18n.tr("Show Omarchy's bar")
            description: OmarchyService.omarchyBarHidden ? I18n.tr("On: Omarchy's bar appears next to Orvix's. Turn Orvix's own bar off in Behavior if you want only this one.") : I18n.tr("Off: Orvix keeps the only bar, and Omarchy's widgets stay off screen")
            checked: !OmarchyService.omarchyBarHidden
            onToggled: value => OmarchyService.setHideOmarchyBar(!value)
        }

        SettingRow {
            visible: OmarchyBarWidgets.available
            label: I18n.tr("Refresh the list")
            description: I18n.tr("Read Omarchy's catalogue and what is on its bar again")
            enabled: !OmarchyBarWidgets.loading

            ActionButton {
                icon: "\u{f0450}"
                text: OmarchyBarWidgets.loading ? I18n.tr("Reading…") : I18n.tr("Refresh")
                enabled: !OmarchyBarWidgets.loading
                onClicked: OmarchyBarWidgets.refresh()
            }
        }

        InfoRow {
            visible: OmarchyBarWidgets.error !== ""
            label: I18n.tr("Problem")
            value: OmarchyBarWidgets.error
        }
    }

    // The same features, natively on Orvix's bar, where Orvix has them
    SettingsGroup {
        title: I18n.tr("The same, on Orvix's bar")

        InfoRow {
            label: I18n.tr("Built in")
            value: I18n.tr("Network, Bluetooth, audio, battery, clock, tray and workspaces already draw on Orvix's bar: Widgets, Center and Tray above. They are Orvix's own, so they work with Omarchy absent.")
        }

        SettingRow {
            label: I18n.tr("Where they are")
            description: I18n.tr("Widgets: launcher and workspaces. Center: clock, media, system, weather, keyboard layout. Tray: the system tray and its items.")

            ActionButton {
                text: I18n.tr("Open")
                onClicked: {
                    StateService.set("bar.settingsTab", "widgets");
                    SettingsService.open("bar");
                }
            }
        }
    }

    // Omarchy's own, by category
    Repeater {
        model: OmarchyBarWidgets.omarchyCategories

        SettingsGroup {
            id: omarchyCategory

            required property var modelData

            visible: OmarchyBarWidgets.available && omarchyCategory.modelData.items.length > 0
            // The first one says where these come from; the rest just name
            // their category
            title: (omarchyCategory.modelData.category !== "" ? omarchyCategory.modelData.category : I18n.tr("Other")) + " · " + I18n.tr("Omarchy")

            Repeater {
                model: omarchyCategory.modelData.items
                delegate: WidgetRow {}
            }
        }
    }

    // Installed on top of Omarchy: git plugins and hand-written ones
    SettingsGroup {
        visible: OmarchyBarWidgets.available && OmarchyBarWidgets.communityWidgets.length === 0
        title: I18n.tr("Installed widgets")

        InfoRow {
            label: I18n.tr("None yet")
            value: I18n.tr("Add one with omarchy plugin add <git-url>, or drop a folder in ~/.config/omarchy/plugins. It shows here, next to Omarchy's own.")
        }
    }

    Repeater {
        model: OmarchyBarWidgets.communityCategories

        SettingsGroup {
            id: communityCategory

            required property var modelData

            visible: OmarchyBarWidgets.available
            title: (communityCategory.modelData.category !== "" ? communityCategory.modelData.category : I18n.tr("Other")) + " · " + I18n.tr("Installed")

            Repeater {
                model: communityCategory.modelData.items
                delegate: WidgetRow {}
            }
        }
    }

    // While a toggle waits for Omarchy's shell to come up
    SettingsGroup {
        visible: OmarchyBarWidgets.available && OmarchyBarWidgets.startingMessage !== ""
        title: I18n.tr("Working")

        InfoRow {
            label: OmarchyBarWidgets.startingMessage
            value: I18n.tr("A moment…")
        }
    }

    SettingsGroup {
        visible: OmarchyBarWidgets.error !== ""
        title: I18n.tr("Problem")

        InfoRow {
            label: OmarchyBarWidgets.error
            value: I18n.tr("Nothing was changed")
        }
    }

    // One Omarchy bar widget: its name and description, and the switch that
    // adds it to or removes it from Omarchy's bar
    component WidgetRow: SettingRow {
        id: widgetRow

        required property var modelData

        label: widgetRow.modelData.name
        description: widgetRow.modelData.description
        // Not gated on the shell any more: a toggle starts it when it has to,
        // which is the only way to change Omarchy's plugins. Only a change in
        // flight blocks another.
        enabled: !OmarchyBarWidgets.actionRunning && !OmarchyBarWidgets._startingShell

        QsSwitch {
            checked: widgetRow.modelData.enabled
            onToggled: {
                OmarchyBarWidgets.toggle(widgetRow.modelData.id, checked);
                // Clicking breaks the binding; the catalogue is the source of
                // truth and comes back after the action
                checked = Qt.binding(() => widgetRow.modelData.enabled);
            }
        }
    }
}
