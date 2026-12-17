import ServiceManagement
import XCTest
@testable import DictadoApliArte

final class LaunchAtLoginTests: XCTestCase {
    func testReadsSystemStatusRatherThanAStoredPreference() {
        let service = FakeLoginItemService()
        let manager = LaunchAtLoginManager(service: service)

        XCTAssertFalse(manager.isEnabled)
        service.status = .enabled
        XCTAssertTrue(manager.isEnabled)
        service.status = .requiresApproval
        XCTAssertFalse(manager.isEnabled)
        XCTAssertEqual(service.registrations + service.unregistrations, 0)
    }

    func testRegistersAndUnregistersOnSuccessiveClicks() {
        let service = FakeLoginItemService()
        let manager = LaunchAtLoginManager(service: service)

        XCTAssertNil(manager.toggle())
        XCTAssertTrue(manager.isEnabled)
        XCTAssertEqual(service.registrations, 1)
        XCTAssertEqual(service.unregistrations, 0)

        XCTAssertNil(manager.toggle())
        XCTAssertFalse(manager.isEnabled)
        XCTAssertEqual(service.registrations, 1)
        XCTAssertEqual(service.unregistrations, 1)
    }

    func testPendingApprovalStaysUncheckedAndDoesNotReregister() {
        let service = FakeLoginItemService()
        service.statusAfterRegister = .requiresApproval
        let manager = LaunchAtLoginManager(service: service)

        XCTAssertEqual(manager.toggle(), .approvalRequired)
        XCTAssertFalse(manager.isEnabled)
        XCTAssertEqual(manager.toggle(), .approvalRequired)
        XCTAssertEqual(service.registrations, 1)
        XCTAssertEqual(service.unregistrations, 0)
        XCTAssertTrue(LaunchAtLoginManager.Notice.approvalRequired.message.contains("Ítems de inicio"))
    }

    func testApprovalIsReportedEvenIfRegistrationThrows() {
        let service = FakeLoginItemService()
        service.statusAfterRegister = .requiresApproval
        service.registerError = TestError.failed
        let manager = LaunchAtLoginManager(service: service)

        XCTAssertEqual(manager.toggle(), .approvalRequired)
        XCTAssertFalse(manager.isEnabled)
    }

    func testFailuresKeepTheCheckboxSynchronizedWithSystemStatus() {
        let service = FakeLoginItemService()
        service.statusAfterRegister = .notRegistered
        service.registerError = TestError.failed
        let manager = LaunchAtLoginManager(service: service)

        XCTAssertEqual(manager.toggle(), .couldNotEnable)
        XCTAssertFalse(manager.isEnabled)

        service.status = .enabled
        service.statusAfterUnregister = .enabled
        service.unregisterError = TestError.failed
        XCTAssertEqual(manager.toggle(), .couldNotDisable)
        XCTAssertTrue(manager.isEnabled)
    }

    func testRegistersFromNotFoundStatusOnFirstEnable() {
        let service = FakeLoginItemService()
        service.status = .notFound
        service.statusAfterRegister = .enabled
        let manager = LaunchAtLoginManager(service: service)

        XCTAssertFalse(manager.isEnabled)
        XCTAssertNil(manager.toggle())
        XCTAssertTrue(manager.isEnabled)
        XCTAssertEqual(service.registrations, 1)
        XCTAssertEqual(service.unregistrations, 0)
    }

    func testUnregisterSucceedsWhenSystemReturnsNotFound() {
        let service = FakeLoginItemService()
        service.status = .enabled
        service.statusAfterUnregister = .notFound
        let manager = LaunchAtLoginManager(service: service)

        XCTAssertNil(manager.toggle())
        XCTAssertFalse(manager.isEnabled)
        XCTAssertEqual(service.unregistrations, 1)
    }

    func testNotFoundAfterRegistrationAttemptReportsServiceUnavailable() {
        let service = FakeLoginItemService()
        service.status = .notFound
        service.statusAfterRegister = .notFound
        service.registerError = TestError.failed
        let manager = LaunchAtLoginManager(service: service)

        XCTAssertEqual(manager.toggle(), .serviceUnavailable)
        XCTAssertFalse(manager.isEnabled)
        XCTAssertEqual(service.registrations, 1)
        XCTAssertEqual(service.unregistrations, 0)
    }
}

private enum TestError: Error { case failed }

private final class FakeLoginItemService: LoginItemService {
    var status: SMAppService.Status = .notRegistered
    var statusAfterRegister: SMAppService.Status = .enabled
    var statusAfterUnregister: SMAppService.Status = .notRegistered
    var registerError: Error?
    var unregisterError: Error?
    private(set) var registrations = 0
    private(set) var unregistrations = 0

    func register() throws {
        registrations += 1
        status = statusAfterRegister
        if let registerError { throw registerError }
    }

    func unregister() throws {
        unregistrations += 1
        status = statusAfterUnregister
        if let unregisterError { throw unregisterError }
    }
}
