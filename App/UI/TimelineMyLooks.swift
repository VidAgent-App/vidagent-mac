// Filters › Mine › Manage: the person's imported looks, kept on this device (MyLooks), to rename or remove.
import SwiftUI

struct MyLooksSheet: View {
  /// A look was removed (the selected clip lets go of it).
  let removed: (String) -> Void
  let done: () -> Void
  @State private var looks = MyLooks.shared
  @State private var problem: String?
  @State private var renaming: String?
  @State private var newName = ""

  var body: some View {
    NavigationStack {
      List {
        if let problem {
          Text(problem).font(.caption).foregroundStyle(.red).accessibilityIdentifier("timeline.myLooks.problem")
        }
        Section {
          ForEach(looks.names, id: \.self) { row($0) }
        } footer: {
          Text("Looks you import are kept on this Mac. Swipe a look to rename or remove it.")
        }
      }
      .navigationTitle("My looks")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: done).accessibilityIdentifier("timeline.myLooks.done") } }
      .alert("Rename look", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
        TextField("Name", text: $newName).accessibilityIdentifier("timeline.myLooks.name")
        Button("Save") {
          guard let old = renaming else { return }
          problem = nil
          do { try looks.rename(old, to: newName) } catch { problem = error.localizedDescription }
        }
        Button("Cancel", role: .cancel) {}
      }
    }
    .preferredColorScheme(.dark)
  }

  private func row(_ name: String) -> some View {
    HStack(spacing: 12) {
      Image(systemName: "camera.filters").foregroundStyle(VA.gold).frame(width: 24)
      Text(name).foregroundStyle(VA.text).lineLimit(1)
      Spacer()
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("timeline.myLooks.row.\(name)")
    .swipeActions {
      Button("Remove", role: .destructive) { looks.remove(name); removed(name) }
        .accessibilityIdentifier("timeline.myLooks.remove")
      Button("Rename") { newName = name; renaming = name }
        .accessibilityIdentifier("timeline.myLooks.rename")
    }
  }
}
