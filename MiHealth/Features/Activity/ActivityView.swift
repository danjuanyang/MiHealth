import SwiftUI

struct ActivityView: View {
    @EnvironmentObject private var container: AppContainer
    var body: some View { ContentUnavailableView("暂无数据", systemImage: "heart") }
}
