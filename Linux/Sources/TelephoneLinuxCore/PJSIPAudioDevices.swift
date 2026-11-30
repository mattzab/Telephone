//
//  PJSIPAudioDevices.swift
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

import Domain
import Foundation
import UseCases

/// System audio devices as seen by PJSIP's ALSA backend. On Linux the "system" and "user agent" device lists are the
/// same list, so the use cases map them by name exactly as they do with CoreAudio and PJSIP on macOS.
public struct PJSIPSystemAudioDevicesFactory: SystemAudioDevicesFactory {
    private let agent: SIPUserAgent

    public init(agent: SIPUserAgent) {
        self.agent = agent
    }

    public func make() throws -> SystemAudioDevices {
        return SystemAudioDevices(devices: agent.rawAudioDevices().map(SimpleSystemAudioDevice.init))
    }
}

/// The ALSA "default" device (usually routed to PulseAudio or PipeWire) is the system default.
public struct PJSIPDefaultSoundIOFactory: SystemSoundIOFactory {
    private let agent: SIPUserAgent

    public init(agent: SIPUserAgent) {
        self.agent = agent
    }

    public func make() throws -> SystemSoundIO {
        let devices = agent.rawAudioDevices().map(SimpleSystemAudioDevice.init)
        func preferred(_ hasChannels: (SystemAudioDevice) -> Bool) -> SystemAudioDevice {
            for name in ["default", "pipewire", "pulse", "sysdefault"] {
                if let device = devices.first(where: { $0.name == name && hasChannels($0) }) { return device }
            }
            return devices.first(where: hasChannels) ?? NullSystemAudioDevice()
        }
        return SimpleSystemSoundIO(input: preferred(\.hasInputs), output: preferred(\.hasOutputs))
    }
}

extension SimpleSystemAudioDevice {
    init(_ device: SIPUserAgent.AudioDevice) {
        self.init(
            identifier: device.identifier,
            uniqueIdentifier: "\(device.driver):\(device.name)",
            name: device.name,
            inputs: device.inputs,
            outputs: device.outputs,
            isBuiltIn: device.name == "default" || device.name.hasPrefix("sysdefault")
        )
    }
}
