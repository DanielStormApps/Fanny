//
//  SettingsScrollView.swift
//  fanny-macOS
//
//  Created by Daniel Storm on 11/23/26.
//  Copyright © 2026 Daniel Storm. All rights reserved.
//

import Cocoa
import PureLayout

/// A scroll view that holds a vertical stack of settings groups, as wide as the window allows within a minimum and maximum width.
final class SettingsScrollView: NSScrollView {
    
    private let stackView: NSStackView = NSStackView()
    /// Whether each section was last asked to be hidden, keyed by the section view.
    private var sectionHiddenTargets: [ObjectIdentifier: Bool] = [:]
    /// Bumped on every request, so a finished step of an older animation doesn't undo a newer one.
    private var sectionAnimationGenerations: [ObjectIdentifier: Int] = [:]
    
    /// The narrowest the content gets, like System Settings.
    private static let minimumContentWidth: CGFloat = 460.0
    /// The content grows with the window up to this width, so a wide window isn't mostly empty margin.
    /// - Note: Fits a full-width window on a 1408 pt laptop screen beside the sidebar, rounded down to the nearest 100 pt.
    private static let maximumContentWidth: CGFloat = 1100.0
    private static let horizontalInset: CGFloat = 20.0
    
    private static let verticalInset: CGFloat = 20.0
    private static let sectionSpacing: CGFloat = 20.0
    private static let captionSpacing: CGFloat = 6.0
    private static let captionInset: CGFloat = 12.0
    
    // MARK: - Init
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    // MARK: - Setup
    private func setup() {
        hasVerticalScroller = true
        hasHorizontalScroller = false
        drawsBackground = false
        borderType = .noBorder
        autohidesScrollers = true
        
        let documentView: FlippedView = FlippedView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        self.documentView = documentView
        documentView.autoPinEdge(toSuperviewEdge: .top)
        documentView.autoPinEdge(toSuperviewEdge: .leading)
        documentView.autoPinEdge(toSuperviewEdge: .trailing)
        
        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.spacing = SettingsScrollView.sectionSpacing
        documentView.addSubview(stackView)
        stackView.autoPinEdge(toSuperviewEdge: .top, withInset: SettingsScrollView.verticalInset)
        stackView.autoPinEdge(toSuperviewEdge: .bottom, withInset: SettingsScrollView.verticalInset)
        stackView.autoAlignAxis(toSuperviewAxis: .vertical)
        stackView.autoSetDimension(.width, toSize: SettingsScrollView.minimumContentWidth, relation: .greaterThanOrEqual)
        stackView.autoSetDimension(.width, toSize: SettingsScrollView.maximumContentWidth, relation: .lessThanOrEqual)
        
        // Fill the window, inside the margins, as far as the maximum allows.
        NSLayoutConstraint.autoSetPriority(NSLayoutConstraint.Priority.defaultHigh) {
            stackView.autoMatch(.width, to: .width, of: documentView, withOffset: -SettingsScrollView.horizontalInset * 2.0)
        }
    }
    
    // MARK: - Groups
    /// Adds a group with an optional header above it and an optional footnote below it.
    /// - Parameter headerDetail: A view between the header and the group, such as a label the caller updates later.
    /// - Returns: The footnote label, so a caller can change or hide it later.
    @discardableResult
    func addGroup(_ group: NSView, header: String? = nil, headerDetail: NSView? = nil, footer: String? = nil) -> NSTextField? {
        var footerLabel: NSTextField?
        let sectionStackView: NSStackView = NSStackView()
        sectionStackView.orientation = .vertical
        sectionStackView.alignment = .leading
        sectionStackView.spacing = SettingsScrollView.captionSpacing
        
        if let header: String = header {
            let headerLabel: NSTextField = SettingsScrollView.makeCaptionLabel(header, font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold))
            headerLabel.setAccessibilityRole(NSAccessibility.Role(rawValue: "AXHeading"))
            sectionStackView.addArrangedSubview(headerLabel)
            headerLabel.autoPinEdge(toSuperviewEdge: .leading, withInset: SettingsScrollView.captionInset)
            headerLabel.autoPinEdge(toSuperviewEdge: .trailing, withInset: SettingsScrollView.captionInset)
        }
        
        if let headerDetail: NSView = headerDetail {
            sectionStackView.addArrangedSubview(headerDetail)
            headerDetail.autoPinEdge(toSuperviewEdge: .leading, withInset: SettingsScrollView.captionInset)
            headerDetail.autoPinEdge(toSuperviewEdge: .trailing, withInset: SettingsScrollView.captionInset)
        }
        
        sectionStackView.addArrangedSubview(group)
        group.autoPinEdge(toSuperviewEdge: .leading)
        group.autoPinEdge(toSuperviewEdge: .trailing)
        
        if let footer: String = footer {
            let label: NSTextField = SettingsScrollView.makeCaptionLabel(footer, font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize))
            sectionStackView.addArrangedSubview(label)
            label.autoPinEdge(toSuperviewEdge: .leading, withInset: SettingsScrollView.captionInset)
            label.autoPinEdge(toSuperviewEdge: .trailing, withInset: SettingsScrollView.captionInset)
            footerLabel = label
        }
        
        stackView.addArrangedSubview(sectionStackView)
        sectionStackView.autoPinEdge(toSuperviewEdge: .leading)
        sectionStackView.autoPinEdge(toSuperviewEdge: .trailing)
        return footerLabel
    }
    
    /// Hides a group added with `addGroup` together with its header and footnote, optionally fading it while the groups below slide into place.
    func setGroupHidden(_ group: NSView, hidden: Bool, animated: Bool = false) {
        guard let section: NSView = group.superview else { return }
        
        let key: ObjectIdentifier = ObjectIdentifier(section)
        // Compare with the last request rather than the view, which lags behind while an animation is still running.
        guard (sectionHiddenTargets[key] ?? section.isHidden) != hidden else { return }
        
        sectionHiddenTargets[key] = hidden
        let generation: Int = (sectionAnimationGenerations[key] ?? 0) + 1
        sectionAnimationGenerations[key] = generation
        
        guard animated && window != nil && NSWorkspace.shared.accessibilityDisplayShouldReduceMotion == false else {
            // A zero-length animation cancels any fade still running, so the section comes back fully opaque.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.0
                section.animator().alphaValue = 1.0
            }
            section.alphaValue = 1.0
            section.isHidden = hidden
            return
        }
        
        let duration: TimeInterval = SettingsRowView.crossfadeDuration
        let isCurrent: () -> Bool = { [weak self] in
            return self?.sectionAnimationGenerations[key] == generation
        }
        
        if hidden {
            // Fade out first, then close the gap, so the section never overlaps the groups sliding up.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                section.animator().alphaValue = 0.0
            } completionHandler: {
                guard isCurrent() else { return }
                
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = duration
                    context.allowsImplicitAnimation = true
                    section.isHidden = true
                    self.layoutSubtreeIfNeeded()
                } completionHandler: {
                    guard isCurrent() else { return }
                    section.alphaValue = 1.0
                }
            }
        }
        else if section.isHidden == false {
            // Still fading out, so fade straight back in rather than snapping to clear first.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                section.animator().alphaValue = 1.0
            }
        }
        else {
            // Open the gap first, then fade the section into it.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.0
                section.animator().alphaValue = 0.0
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                context.allowsImplicitAnimation = true
                section.isHidden = false
                self.layoutSubtreeIfNeeded()
            } completionHandler: {
                guard isCurrent() else { return }
                
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = duration
                    section.animator().alphaValue = 1.0
                }
            }
        }
    }
    
    // MARK: - Helpers
    private static func makeCaptionLabel(_ text: String, font: NSFont) -> NSTextField {
        let label: NSTextField = NSTextField(wrappingLabelWithString: text)
        label.isSelectable = false
        label.font = font
        label.textColor = NSColor.secondaryLabelColor
        return label
    }
}

/// A view whose origin is at the top left, so scrolled content starts at the top.
private final class FlippedView: NSView {
    
    override var isFlipped: Bool {
        return true
    }
    
    /// A click on the pane's background ends text editing, so a typed value is saved like it is in System Settings.
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(nil)
        super.mouseDown(with: event)
    }
}
