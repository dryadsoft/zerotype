import XCTest
@testable import ZeroTypeCore

final class MultipartFormDataTests: XCTestCase {
    func testMultipartEncodesFieldsAndBinaryFile() {
        var form = MultipartFormData(boundary: "TEST-BOUNDARY")
        form.addField(name: "model", value: "whisper-large-v3-turbo")
        form.addField(name: "response_format", value: "json")
        let audioBytes = Data([0x52, 0x49, 0x46, 0x46, 0x00, 0xFF, 0x10])
        form.addFile(name: "file", filename: "audio.wav", mimeType: "audio/wav", data: audioBytes)

        let (contentType, body) = form.finalize()
        XCTAssertEqual(contentType, "multipart/form-data; boundary=TEST-BOUNDARY")

        let headerText = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(headerText.contains("--TEST-BOUNDARY\r\n"))
        XCTAssertTrue(headerText.contains("Content-Disposition: form-data; name=\"model\"\r\n\r\nwhisper-large-v3-turbo\r\n"))
        XCTAssertTrue(headerText.contains("Content-Disposition: form-data; name=\"response_format\"\r\n\r\njson\r\n"))
        XCTAssertTrue(headerText.contains("filename=\"audio.wav\""))
        XCTAssertTrue(headerText.contains("Content-Type: audio/wav\r\n\r\n"))
        XCTAssertTrue(headerText.hasSuffix("--TEST-BOUNDARY--\r\n"))
        XCTAssertNotNil(body.range(of: audioBytes))
    }
}
