import AVFoundation
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let asset = AVURLAsset(url: url)
let sem = DispatchSemaphore(value: 0)
Task {
  let track = try! await asset.loadTracks(withMediaType: .audio)[0]
  let reader = try! AVAssetReader(asset: asset)
  let out = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVNumberOfChannelsKey: 1, AVSampleRateKey: 48000, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
  reader.add(out); reader.startReading()
  var idx = 0; var found = -1; var firstPTS = -1.0
  while let sb = out.copyNextSampleBuffer() {
    if firstPTS < 0 { firstPTS = CMSampleBufferGetPresentationTimeStamp(sb).seconds }
    let bb = CMSampleBufferGetDataBuffer(sb)!; var len = 0; var ptr: UnsafeMutablePointer<Int8>?
    CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr)
    let n = len / 4
    ptr!.withMemoryRebound(to: Float.self, capacity: n) { f in
      for k in 0..<n where found < 0 && abs(f[k]) > 0.2 { found = idx + k }
    }
    idx += n
  }
  print("first pts", firstPTS, "click at", Double(found)/48000)
  sem.signal()
}
sem.wait()
