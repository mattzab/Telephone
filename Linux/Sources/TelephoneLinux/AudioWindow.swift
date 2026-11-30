//
//  AudioWindow.swift
//  Telephone
//
//  Copyright © 2008-2016 Alexey Kuznetsov
//  Copyright © 2016-2022 64 Characters
//
//  Telephone is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  Telephone is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//

import CGtk
import Domain
import Foundation
import TelephoneLinuxCore
import UseCases

/// Sound input/output selection backed by the SettingsSoundIOLoadUseCase and SettingsSoundIOSaveUseCase.
@MainActor
final class AudioWindow {
    let window: Widget
    private let controller: TelephoneController
    private var inputNames: [String] = []
    private var outputNames: [String] = []
    private var input: Widget!
    private var output: Widget!
    var onClose: (() -> Void)?

    init(controller: TelephoneController, parent: Widget?) {
        self.controller = controller
        window = TelephoneLinux.window(title: "Audio Devices", width: 420, height: 0)
        if let parent {
            gtk_window_set_transient_for(gcast(raw(window)), gcast(raw(parent)))
        }
        gtk_window_set_modal(gcast(raw(window)), gTrue)
        build()
    }

    private func build() {
        let selection = try? controller.soundSelection()
        inputNames = selection?.devices.input.map(\.name) ?? []
        outputNames = selection?.devices.output.map(\.name) ?? []
        input = dropDown(["System Default"] + inputNames, selected: index(of: selection?.soundIO.input, in: inputNames))
        output = dropDown(["System Default"] + outputNames, selected: index(of: selection?.soundIO.output, in: outputNames))

        let form = grid(rowSpacing: 8, columnSpacing: 12)
        attach(form, label("Microphone", classes: ["dim-label"], xalign: 1), column: 0, row: 0)
        attach(form, expand(input), column: 1, row: 0)
        attach(form, label("Speaker", classes: ["dim-label"], xalign: 1), column: 0, row: 1)
        attach(form, expand(output), column: 1, row: 1)

        var notes = "Devices come from ALSA; “default” follows PulseAudio or PipeWire. The ringtone plays through the speaker."
        if controller.agent.configuration.usesNullAudio {
            notes = "Running with --null-audio: no sound device is used."
        } else if inputNames.isEmpty && outputNames.isEmpty {
            notes = "No sound devices were found."
        }
        let hint = label(notes, classes: ["dim-label", "caption"], xalign: 0)
        gtk_label_set_wrap(gcast(raw(hint)), gTrue)

        let cancel = button("Cancel") { [weak self] in self?.close() }
        let save = button("Save", classes: ["suggested-action"]) { [weak self] in self?.save() }
        let actions = hbox(spacing: 8, [expand(label("")), cancel, save])
        let content = vbox(spacing: 12, [form, hint, actions])
        setMargins(content, 18)
        setChild(window, content)
        onBoolSignal(raw(window), "close-request") { [weak self] in
            self?.onClose?()
            return false
        }
    }

    private func index(of item: SystemDefaultingSoundIO.Item?, in names: [String]) -> Int {
        guard case let .device(name)? = item, let index = names.firstIndex(of: name) else { return 0 }
        return index + 1
    }

    private func item(_ dropDown: Widget, _ names: [String]) -> SystemDefaultingSoundIO.Item {
        let index = selectedIndex(dropDown)
        return index > 0 && index <= names.count ? .device(name: names[index - 1]) : .systemDefault
    }

    func present() {
        TelephoneLinux.present(window)
    }

    private func save() {
        let outputItem = item(output, outputNames)
        controller.saveSoundIO(
            SystemDefaultingSoundIO(input: item(input, inputNames), output: outputItem, ringtoneOutput: outputItem)
        )
        close()
    }

    private func close() {
        onClose?()
        destroyWindow(window)
    }
}
