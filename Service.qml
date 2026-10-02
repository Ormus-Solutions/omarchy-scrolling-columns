import QtQuick

// The tiling lives in hypr.lua, loaded from the user's Hyprland config.
// This service exists so Omarchy can install and enable the plugin.
Item {
  id: root
  property var shell: null
}
