# Third-party notices for WattLens Community 4.0

The [Apache 2.0 license](LICENSE) covers original WattLens work. The following
components retain their own terms in source and binary distributions. For a
built app the corresponding texts live in `Contents/Resources/Licenses`.
Keep the entire notices directory when redistributing a build.

| Component | Source and scope | Terms shipped here |
| --- | --- | --- |
| WhatCable v1.5.1 | [Public code at 18d6ad0](https://github.com/darrylmorley/whatcable/tree/18d6ad0c828c102524ccba4db4e38d772f1df811/Sources). Adapted WhatCableCore and WhatCableDarwinBackend, including translations. Copyright (c) 2026 Darryl Morley. No proprietary plugins. The resource bridge WattLensResources.swift is WattLens work. | [MIT with scope statement](Vendor/LICENSE), [upstream notices](Vendor/THIRD_PARTY_NOTICES.md) |
| edid-decode | WhatCable's three display ports credited in the original notices. The replacement DMT and VIC table is derived separately from [edid-decode at 95ad25f](https://github.com/gjasny/v4l-utils/tree/95ad25f6a77a0a6650f5f657ac2c5046efcd04a0/utils/edid-decode), including Red Hat and Cisco copyright notices. The last section of the unmodified upstream notices describes their earlier tables. WattLens ships the regenerated table. | [MIT](LICENSES/edid-decode-MIT.txt) |
| The USB ID Repository | [Source and licensing options](https://usb-ids.gowdy.us/). Vendor names and identifiers extracted from usb.ids dated 2026-11-25. Distributed under the BSD option. No official registry or certification database is included. | [BSD-3-Clause](LICENSES/USB-IDs-BSD-3-Clause.txt) |
| Sparkle 2.11.0 | Optional build only. [Framework license and bundled notices](https://github.com/sparkle-project/Sparkle/blob/2.11.0/LICENSE) cover Sparkle, bspatch/bsdiff, sais-lite, Ed25519 and SUSignatureVerifier. The license file accompanies all builds for reference. | [Complete upstream terms](LICENSES/Sparkle-2.11.0.txt) |

The two edid-decode input files for the generated display table credit
Adam Jackson (author) and Hans Verkuil (maintainer) and carry these notices.

    Copyright 2006-2012 Red Hat, Inc.
    Copyright 2018-2020 Cisco Systems, Inc. and/or its affiliates. All rights reserved.

The [LinuxTV repository](https://git.linuxtv.org/v4l-utils.git) revision
`f341ed8e3742118a86619e5f499017db2de30d94` cited in WhatCable's notices
also provides the referenced CTA, DisplayID and VTB layouts. The five files
checked credit Adam Jackson and Hans Verkuil. Additional copyright lines follow.

    Copyright 2018-2021 Cisco Systems, Inc. and/or its affiliates. All rights reserved.
    Copyright 2019-2020 Cisco Systems, Inc. and/or its affiliates. All rights reserved.

SQLite and macOS frameworks are linked from the host system. This release
contains no SDK, system library source, or pre-populated monitoring history.
All product names belong to their respective owners. Vendor IDs, negotiated
PD limits and device-reported XIDs do not establish authenticity or certification.
