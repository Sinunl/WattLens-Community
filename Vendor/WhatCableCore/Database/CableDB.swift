// WattLens Community adaptation of WhatCable's vendor lookup. See Vendor/LICENSE.
// SPDX-License-Identifier: MIT
import Foundation

/// Display names only. No USB-IF registration, brand or certification inference.
public enum CableDB {
    private static let vendors: [Int: String] = {
        guard let url = Bundle.module.url(forResource: "community-vendors", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var result = [Int: String]()
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 2, fields[0].count == 4,
                  let vid = Int(fields[0], radix: 16), (1..<65535).contains(vid),
                  !fields[1].isEmpty, result[vid] == nil else { return [:] }
            result[vid] = String(fields[1])
        }
        return result
    }()
    public static var vendorCount: Int { vendors.count }
    public static func vendorName(vid: Int) -> String? { vendors[vid] }
}
