import AgentKit
import AgentKitUI
import EditRunKit
import SwiftUI

extension ModelPickerView {
    /// The model list from the user's settings (their keys and providers decide which models are usable). The picker is
    /// made once per push, so search text survives the parent redrawing.
    init(settings: AgentSettingsModel, mode: ModelPickerModel.Mode, selected: AgentModel?, query: String = "",
         onPick: @escaping (AgentModel) -> Void) {
        self.init(picker: settings.picker(mode, current: selected), selected: selected, query: query, onPick: onPick)
    }
}
