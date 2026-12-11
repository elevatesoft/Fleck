import Darwin
import Foundation
import Testing

@testable import FleckAgentBridge

@Suite(.timeLimit(.minutes(1)))
struct FleckMCPBoundedStdioTransportTests {
  @Test func fullInputBufferPreservesAllFramesBeforeTruncatedEOF() async throws {
    let input = Pipe()
    let output = Pipe()
    defer { withExtendedLifetime((input, output)) {} }
    let transport = FleckMCPBoundedStdioTransport(
      inputDescriptor: input.fileHandleForReading.fileDescriptor,
      outputDescriptor: output.fileHandleForWriting.fileDescriptor
    )
    let frameCount = FleckMCPModernDispatcher.maximumConcurrentRequests * 3
    let frames = (0..<frameCount).map { "frame-\($0)" }
    try input.fileHandleForWriting.write(
      contentsOf: Data((frames.joined(separator: "\n") + "\npartial").utf8))
    try input.fileHandleForWriting.close()

    try await transport.connect()
    var iterator = await transport.receive().makeAsyncIterator()
    for frame in frames {
      #expect(try await iterator.next() == Data(frame.utf8))
    }
    do {
      _ = try await iterator.next()
      Issue.record("Expected EOF after an incomplete frame to fail")
    } catch {
      #expect(String(describing: error) == "truncatedMessage")
    }
    #expect(try await iterator.next() == nil)
    await transport.disconnect()
  }

  @Test func emptyInputResumesForLaterBytesAndDisconnectPreservesBorrowedDescriptors()
    async throws
  {
    let input = Pipe()
    let output = Pipe()
    defer { withExtendedLifetime((input, output)) {} }
    let inputDescriptor = input.fileHandleForReading.fileDescriptor
    let outputDescriptor = output.fileHandleForWriting.fileDescriptor
    let transport = FleckMCPBoundedStdioTransport(
      inputDescriptor: inputDescriptor,
      outputDescriptor: outputDescriptor
    )
    try await transport.connect()
    let stream = await transport.receive()
    var iterator = stream.makeAsyncIterator()
    try input.fileHandleForWriting.write(contentsOf: Data("par".utf8))
    await Task.yield()
    try input.fileHandleForWriting.write(contentsOf: Data("tial\n".utf8))
    #expect(try await iterator.next() == Data("partial".utf8))

    let idleConsumer = Task {
      var idleIterator = stream.makeAsyncIterator()
      return try await idleIterator.next()
    }
    await transport.disconnect()
    #expect(try await idleConsumer.value == nil)
    let inputFlags = fcntl(inputDescriptor, F_GETFL)
    #expect(inputFlags >= 0 && inputFlags & O_NONBLOCK != 0)
    #expect(fcntl(outputDescriptor, F_GETNOSIGPIPE) == 1)

    try await transport.connect()
    #expect(try await iterator.next() == nil)
    try await transport.send(Data("reconnected".utf8))
    let expectedOutput = Data("reconnected\n".utf8)
    #expect(
      try output.fileHandleForReading.read(upToCount: expectedOutput.count) == expectedOutput)
    await transport.disconnect()
  }
}
