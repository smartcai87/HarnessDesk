import Foundation
import Darwin

// Exchange complete bundles only after signing, verification and archiving succeed.
let staged = CommandLine.arguments[1]
let destination = CommandLine.arguments[2]
let flags = FileManager.default.fileExists(atPath: destination) ? RENAME_SWAP : RENAME_EXCL
guard renamex_np(staged, destination, UInt32(flags)) == 0 else {
    perror("Could not install Harness Desk")
    exit(1)
}
