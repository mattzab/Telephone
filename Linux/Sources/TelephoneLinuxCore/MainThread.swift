//
//  MainThread.swift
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

import Foundation

/// Delivers work to the UI thread. PJSIP reports events on its own worker threads; the GTK front end installs an
/// executor that hops onto the GLib main loop, tests can install a synchronous or dispatch-based one.
public enum MainThread {
    public typealias Executor = @Sendable (@escaping @Sendable () -> Void) -> Void

    nonisolated(unsafe) public static var executor: Executor = { work in
        DispatchQueue.main.async(execute: work)
    }

    public static func async(_ work: @escaping @Sendable () -> Void) {
        executor(work)
    }
}
