import CoreGraphics
import Foundation

public enum WindowIdentityValidator {
    public static func validatedWindowID(
        candidate: CGWindowID?,
        expectedPID: pid_t,
        ownerPID: (CGWindowID) -> pid_t?
    ) -> CGWindowID? {
        guard let candidate, candidate != 0 else {
            return nil
        }

        guard ownerPID(candidate) == expectedPID else {
            return nil
        }

        return candidate
    }
}

public enum AXRemoteTokenBuilder {
    public static func token(pid: pid_t, elementID: UInt64) -> Data {
        var token = Data()
        var pid = pid
        var zero = Int32(0)
        var magic = Int32(0x636f636f)
        var elementID = elementID
        token.append(Data(bytes: &pid, count: MemoryLayout.size(ofValue: pid)))
        token.append(Data(bytes: &zero, count: MemoryLayout.size(ofValue: zero)))
        token.append(Data(bytes: &magic, count: MemoryLayout.size(ofValue: magic)))
        token.append(Data(bytes: &elementID, count: MemoryLayout.size(ofValue: elementID)))
        return token
    }
}
