// The Edit Pilot's message box on the Mac. Return sends, Shift-Return starts a new line, ⌘Return sends too, Esc lets go
// of the keyboard, ⌘. stops a running turn and ↑ in an empty box brings back the last message. It lets go of the keyboard
// as soon as the person clicks anywhere else in the window, so Space and the editor's other single keys reach the
// timeline again (the Timeline menu's letters and Space give way to whatever text view holds the keyboard: TimelineMenu).
// Typing in Japanese or Chinese never sends half-way: while there's marked text, Return confirms it as usual.
//
// While a suggestion list is open (@ to name a clip, / for a command), ↑ ↓ move through it, Return or Tab picks and Esc
// closes it. Pasting or dropping a picture attaches it instead of inserting it.
//
// The Return / Shift-Return key commands, the marked-text guard and the picture paste/drop are adapted from T3 Code's composer
// (apps/mobile/modules/t3-composer-editor/ios/T3ComposerEditorView.swift; MIT License, Copyright (c) 2026 T3 Tools Inc.;
// the notice ships on the app's Credits page, App/UI/Credits.swift).
import SwiftUI
import UIKit

struct EditPilotComposer: UIViewRepresentable {
  @Binding var text: String
  @Binding var focused: Bool
  var placeholder: String
  var enabled: Bool = true
  var maxLines: Int = 6
  var onSubmit: () -> Void
  var onStop: () -> Void = {}
  /// The text ↑ brings back into an empty box (the last message sent), or nil.
  var recall: () -> String? = { nil }
  /// A suggestion list is open over the box: the keys below go to it.
  var suggesting = false
  var onSuggestionKey: (EditPilotSuggestionKey) -> Void = { _ in }
  /// Pictures pasted or dropped into the box.
  var onPasteImages: ([UIImage]) -> Void = { _ in }

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeUIView(context: Context) -> EditPilotComposerTextView {
    let tv = EditPilotComposerTextView()
    tv.delegate = context.coordinator
    tv.backgroundColor = .clear
    tv.font = .systemFont(ofSize: 12)
    tv.textColor = UIColor(MacTheme.textPrimary)
    tv.tintColor = UIColor(MacTheme.accent)
    tv.textContainerInset = .zero
    tv.textContainer.lineFragmentPadding = 0
    tv.isScrollEnabled = false
    tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    tv.setContentHuggingPriority(.defaultLow, for: .horizontal)
    tv.accessibilityIdentifier = "mac.editPilotComposer"
    context.coordinator.wire(tv)
    return tv
  }

  func updateUIView(_ tv: EditPilotComposerTextView, context: Context) {
    context.coordinator.parent = self
    context.coordinator.wire(tv)
    if tv.text != text {
      tv.text = text
      tv.invalidateIntrinsicContentSize()
    }
    tv.placeholder = placeholder
    tv.refreshPlaceholder()
    if tv.isEditable != enabled { tv.isEditable = enabled }
    if focused, enabled, !tv.isFirstResponder, tv.window != nil {
      DispatchQueue.main.async { _ = tv.becomeFirstResponder() }
    } else if !focused, tv.isFirstResponder {
      DispatchQueue.main.async { _ = tv.resignFirstResponder() }
    }
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: EditPilotComposerTextView, context: Context) -> CGSize? {
    let width = max(40, proposal.width ?? 240)
    let lineHeight = uiView.font?.lineHeight ?? 15
    let cap = lineHeight * CGFloat(maxLines)
    let fit = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
    let scroll = fit > cap + 0.5
    if uiView.isScrollEnabled != scroll {
      DispatchQueue.main.async { uiView.isScrollEnabled = scroll }
    }
    return CGSize(width: width, height: ceil(min(max(lineHeight, fit), cap)))
  }

  @MainActor final class Coordinator: NSObject, UITextViewDelegate {
    var parent: EditPilotComposer

    init(_ parent: EditPilotComposer) { self.parent = parent }

    func wire(_ tv: EditPilotComposerTextView) {
      tv.onSubmit = { [weak self] in self?.parent.onSubmit() }
      tv.onStop = { [weak self] in self?.parent.onStop() }
      tv.onEscape = { [weak self, weak tv] in
        _ = tv?.resignFirstResponder()
        self?.setFocused(false)
      }
      tv.onRecall = { [weak self] in self?.parent.recall() }
      tv.suggesting = { [weak self] in self?.parent.suggesting ?? false }
      tv.onSuggestionKey = { [weak self] key in self?.parent.onSuggestionKey(key) }
      tv.onPasteImages = { [weak self] images in self?.parent.onPasteImages(images) }
    }

    func textViewDidChange(_ textView: UITextView) {
      if parent.text != textView.text { parent.text = textView.text }
      (textView as? EditPilotComposerTextView)?.refreshPlaceholder()
      textView.invalidateIntrinsicContentSize()
    }

    func textViewDidBeginEditing(_ textView: UITextView) { setFocused(true) }
    func textViewDidEndEditing(_ textView: UITextView) { setFocused(false) }

    private func setFocused(_ value: Bool) {
      guard parent.focused != value else { return }
      DispatchQueue.main.async { [weak self] in
        guard let self, self.parent.focused != value else { return }
        self.parent.focused = value
      }
    }
  }
}

enum EditPilotSuggestionKey { case up, down, pick, dismiss }

final class EditPilotComposerTextView: UITextView {
  var suggesting: (() -> Bool)?
  var onSuggestionKey: ((EditPilotSuggestionKey) -> Void)?
  var onPasteImages: (([UIImage]) -> Void)?
  var onSubmit: (() -> Void)?
  var onStop: (() -> Void)?
  var onEscape: (() -> Void)?
  var onRecall: (() -> String?)?
  var placeholder = "" { didSet { if placeholderLabel.text != placeholder { placeholderLabel.text = placeholder } } }

  private let placeholderLabel = UILabel()
  private var outsideClick: OutsideClickRecognizer?

  override init(frame: CGRect, textContainer: NSTextContainer?) {
    super.init(frame: frame, textContainer: textContainer)
    placeholderLabel.font = .systemFont(ofSize: 12)
    placeholderLabel.textColor = UIColor(MacTheme.textMuted)
    placeholderLabel.numberOfLines = 1
    placeholderLabel.lineBreakMode = .byTruncatingTail
    placeholderLabel.isAccessibilityElement = false
    addSubview(placeholderLabel)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override var text: String! {
    didSet { refreshPlaceholder() }
  }

  func refreshPlaceholder() {
    placeholderLabel.isHidden = !(text ?? "").isEmpty
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let lineHeight = font?.lineHeight ?? 15
    placeholderLabel.frame = CGRect(x: textContainerInset.left, y: textContainerInset.top,
                                    width: max(0, bounds.width - textContainerInset.left - textContainerInset.right),
                                    height: ceil(lineHeight))
  }

  // MARK: Keys

  override var keyCommands: [UIKeyCommand]? {
    var commands = super.keyCommands ?? []
    // While there's marked text (an input method composing a word), Return confirms it: never send half a word.
    guard isEditable, markedTextRange == nil else { return commands }
    if suggesting?() == true {
      commands.append(command("\r", [], #selector(suggestionPick), title: "Choose"))
      commands.append(command("\t", [], #selector(suggestionPick), title: "Choose"))
      commands.append(command(UIKeyCommand.inputUpArrow, [], #selector(suggestionUp), title: "Previous"))
      commands.append(command(UIKeyCommand.inputDownArrow, [], #selector(suggestionDown), title: "Next"))
      commands.append(command(UIKeyCommand.inputEscape, [], #selector(suggestionDismiss), title: "Close List"))
      commands.append(command("\r", .shift, #selector(insertNewline), title: "New Line"))
      return commands
    }
    commands.append(command("\r", [], #selector(submitMessage), title: "Send"))
    commands.append(command("\r", .command, #selector(submitMessage), title: "Send"))
    commands.append(command("\r", .shift, #selector(insertNewline), title: "New Line"))
    commands.append(command(UIKeyCommand.inputEscape, [], #selector(escapeBox), title: "Leave Message Box"))
    commands.append(command(".", .command, #selector(stopTurn), title: "Stop"))
    if (text ?? "").isEmpty {
      commands.append(command(UIKeyCommand.inputUpArrow, [], #selector(recallLast), title: "Last Message"))
    }
    return commands
  }

  private func command(_ input: String, _ flags: UIKeyModifierFlags, _ action: Selector, title: String) -> UIKeyCommand {
    let c = UIKeyCommand(input: input, modifierFlags: flags, action: action)
    c.discoverabilityTitle = title
    c.wantsPriorityOverSystemBehavior = true
    return c
  }

  @objc private func submitMessage() {
    guard isEditable, markedTextRange == nil else { return }
    onSubmit?()
  }

  @objc private func insertNewline() {
    guard isEditable, markedTextRange == nil else { return }
    insertText("\n")
  }

  @objc private func suggestionPick() { onSuggestionKey?(.pick) }
  @objc private func suggestionUp() { onSuggestionKey?(.up) }
  @objc private func suggestionDown() { onSuggestionKey?(.down) }
  @objc private func suggestionDismiss() { onSuggestionKey?(.dismiss) }

  @objc private func escapeBox() { onEscape?() }
  @objc private func stopTurn() { onStop?() }

  @objc private func recallLast() {
    guard isEditable, (text ?? "").isEmpty, let last = onRecall?(), !last.isEmpty else { return }
    text = last
    selectedRange = NSRange(location: (last as NSString).length, length: 0)
    delegate?.textViewDidChange?(self)
  }

  override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
    if action == #selector(submitMessage) || action == #selector(insertNewline) || action == #selector(recallLast) {
      return isEditable && markedTextRange == nil
    }
    if action == #selector(paste(_:)), isEditable, Self.hasImages(UIPasteboard.general.itemProviders) {
      return true
    }
    return super.canPerformAction(action, withSender: sender)
  }

  // MARK: Pictures: pasted or dropped, they're attached rather than typed in

  private static func hasImages(_ providers: [NSItemProvider]) -> Bool {
    !providers.isEmpty && providers.contains { $0.canLoadObject(ofClass: UIImage.self) }
  }

  override func paste(_ sender: Any?) {
    let providers = UIPasteboard.general.itemProviders
    if isEditable, Self.hasImages(providers), !UIPasteboard.general.hasStrings {
      loadImages(from: providers)
      return
    }
    super.paste(sender)
  }

  override func paste(itemProviders: [NSItemProvider]) {
    if isEditable, Self.hasImages(itemProviders) {
      loadImages(from: itemProviders)
      return
    }
    super.paste(itemProviders: itemProviders)
  }

  private func loadImages(from providers: [NSItemProvider]) {
    let imageProviders = providers.filter { $0.canLoadObject(ofClass: UIImage.self) }.prefix(4)
    guard !imageProviders.isEmpty else { return }
    let group = DispatchGroup()
    let found = LoadedImages()
    for (i, provider) in imageProviders.enumerated() {
      group.enter()
      provider.loadObject(ofClass: UIImage.self) { object, _ in
        if let image = object as? UIImage { found.add(i, image) }
        group.leave()
      }
    }
    group.notify(queue: .main) { [weak self] in
      let ordered = found.ordered()
      if !ordered.isEmpty { self?.onPasteImages?(ordered) }
    }
  }

  // MARK: Let go of the keyboard on a click elsewhere

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if let outsideClick, outsideClick.view !== window {
      outsideClick.view?.removeGestureRecognizer(outsideClick)
      self.outsideClick = nil
    }
    guard let window, outsideClick == nil else { return }
    let recognizer = OutsideClickRecognizer(box: self)
    window.addGestureRecognizer(recognizer)
    outsideClick = recognizer
  }

  /// Pictures loading from a paste or drop, kept in the order they came.
  private final class LoadedImages: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [(Int, UIImage)] = []
    func add(_ index: Int, _ image: UIImage) { lock.lock(); items.append((index, image)); lock.unlock() }
    func ordered() -> [UIImage] { lock.lock(); defer { lock.unlock() }; return items.sorted { $0.0 < $1.0 }.map(\.1) }
  }

  /// Watches every click in the window without taking part: one that lands outside the box makes it let go of
  /// the keyboard, then the recognizer fails at once so the click goes on to the timeline, preview or button as usual.
  private final class OutsideClickRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    weak var box: UIView?

    init(box: UIView) {
      self.box = box
      super.init(target: nil, action: nil)
      cancelsTouchesInView = false
      delaysTouchesBegan = false
      delaysTouchesEnded = false
      delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
      defer { state = .failed }
      guard let box, box.isFirstResponder, let touch = touches.first else { return }
      if let hit = touch.view, hit.isDescendant(of: box) { return }
      _ = box.resignFirstResponder()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
  }
}
