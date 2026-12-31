import XCTest
@testable import OCBrowser

final class KlickBrowserAgentTests: XCTestCase {
    private func makeTarget(
        tag: String,
        type: String = "",
        role: String = "",
        text: String = "",
        ariaLabel: String = "",
        hasForm: Bool = false,
        ownFormAction: String = "",
        formAction: String = "",
        hasDownload: Bool = false,
        href: String = "",
        targetAttr: String = ""
    ) -> KlickBrowserAgentRunner.ResolvedClickTarget {
        KlickBrowserAgentRunner.ResolvedClickTarget(
            tag: tag,
            type: type,
            role: role,
            text: text,
            ariaLabel: ariaLabel,
            hasForm: hasForm,
            ownFormAction: ownFormAction,
            formAction: formAction,
            hasDownload: hasDownload,
            href: href,
            targetAttr: targetAttr
        )
    }

    func testDestructiveElementsRequireConfirmationRegardlessOfSelector() {
        XCTAssertTrue(KlickBrowserAgentRunner.elementMayTriggerDestructiveAction(
            makeTarget(tag: "button", type: "submit", text: "Continue")
        ))
        XCTAssertTrue(KlickBrowserAgentRunner.elementMayTriggerDestructiveAction(
            makeTarget(tag: "button", type: "", text: "OK", hasForm: true)
        ))
        XCTAssertTrue(KlickBrowserAgentRunner.elementMayTriggerDestructiveAction(
            makeTarget(tag: "input", type: "submit", text: "Go")
        ))
        XCTAssertTrue(KlickBrowserAgentRunner.elementMayTriggerDestructiveAction(
            makeTarget(tag: "input", type: "button", text: "Next")
        ))
        XCTAssertTrue(KlickBrowserAgentRunner.elementMayTriggerDestructiveAction(
            makeTarget(tag: "div", role: "button", text: "Delete Account")
        ))
        XCTAssertTrue(KlickBrowserAgentRunner.elementMayTriggerDestructiveAction(
            makeTarget(tag: "button", type: "button", ariaLabel: "Submit payment")
        ))
        XCTAssertTrue(KlickBrowserAgentRunner.elementMayTriggerDestructiveAction(
            makeTarget(tag: "a", text: "Receipt", hasDownload: true, href: "/receipt.pdf")
        ))
        XCTAssertTrue(KlickBrowserAgentRunner.elementMayTriggerDestructiveAction(
            makeTarget(tag: "button", type: "button", text: "Go", ownFormAction: "/buy")
        ))
        XCTAssertTrue(KlickBrowserAgentRunner.elementMayTriggerDestructiveAction(
            makeTarget(tag: "a", text: "Open", href: "javascript:submit()")
        ))
        XCTAssertTrue(KlickBrowserAgentRunner.elementMayTriggerDestructiveAction(
            makeTarget(tag: "a", text: "Export", hasForm: true, formAction: "/export", href: "/export", targetAttr: "_blank")
        ))
    }

    func testBenignElementsDoNotRequireConfirmation() {
        XCTAssertFalse(KlickBrowserAgentRunner.elementMayTriggerDestructiveAction(
            makeTarget(tag: "a", text: "Documentation", href: "/docs")
        ))
        XCTAssertFalse(KlickBrowserAgentRunner.elementMayTriggerDestructiveAction(
            makeTarget(tag: "button", type: "button", text: "Expand details")
        ))
        XCTAssertFalse(KlickBrowserAgentRunner.elementMayTriggerDestructiveAction(
            makeTarget(tag: "div", role: "tab", text: "Overview")
        ))
    }

    func testParseResolvedClickTargetAndInspectScriptGeneration() {
        let dict: [String: Any] = [
            "tag": "BUTTON",
            "type": "SUBMIT",
            "role": "",
            "text": "Proceed",
            "ariaLabel": "Delete item",
            "hasForm": true,
            "ownFormAction": "",
            "formAction": "/items/delete",
            "hasDownload": false,
            "href": "",
            "targetAttr": ""
        ]
        let parsed = KlickBrowserAgentRunner.parseResolvedClickTarget(from: dict)
        XCTAssertEqual(parsed?.tag, "button")
        XCTAssertEqual(parsed?.type, "submit")
        XCTAssertEqual(parsed?.hasForm, true)
        XCTAssertEqual(parsed?.ariaLabel, "Delete item")

        let script = CuaInjectedScriptGenerator.generateScript(actionKind: "inspect_click", selector: "ref=1", value: nil)
        XCTAssertTrue(script.contains("inspect_click"))
        XCTAssertTrue(script.contains("closest?.('button, input, a"))
    }
}
