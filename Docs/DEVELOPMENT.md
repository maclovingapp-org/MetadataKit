# Working on Metadata Kit

## Layout

| Folder | What |
| --- | --- |
| `MetadataKitCore/` | Engine: dates, ExifTool session, reader, planner, writer, backups, scanner, presets |
| `MetadataKit/` | SwiftUI app (main window, inspector, History, Settings, onboarding) |
| `MetadataKitCLI/` | `metadatakit` command-line tool (ArgumentParser) |
| `MetadataKitTests/` | Swift Testing unit tests |
| `Vendor/ExifTool/` | ExifTool 13.71, unmodified (see `SOURCE.txt`) |
| `Docs/` | Macloving Mac UI guide, licences |

Build: `xcodegen generate`, then the `MetadataKit` scheme. Tests: `Scripts/test.sh`.
