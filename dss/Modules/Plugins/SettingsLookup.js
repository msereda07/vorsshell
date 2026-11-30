.pragma library
// Nearest ancestor with saveValue + loadValue (a PluginSettings), like DMS's QmlUtils.findSettings.
function find(item) {
    while (item) {
        if (item.saveValue !== undefined && item.loadValue !== undefined)
            return item;
        item = item.parent;
    }
    return null;
}
