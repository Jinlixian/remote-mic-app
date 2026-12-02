import Foundation

/// 写点未就绪期间的语音样本暂存。
///
/// 切换默认输入、蓝牙耳机接入或引擎重建都会让写点短暂判定 `playback_not_ready`。
/// 旧行为是直接丢弃，一次 0.07–1.9 秒的窗口会在词中间造成成段缺字，语音识别随之失败。
/// 这里按到达顺序保留有界的一段音频，恢复后的第一次写入前补回去；超过上限只丢最旧的样本，
/// 并单独计数，保证内存占用与补写延迟都有界。
struct VoiceSampleHoldBuffer: Equatable {
    struct Chunk: Equatable {
        let deliveryGeneration: Int
        let samples: [Int16]
    }

    /// 16 kHz 下 1.5 秒。现场恢复窗口实测 0.07–1.9 秒，留少量余量，
    /// 但不让“补写”退化成把整段语音延后播放。
    static let defaultSampleLimit = 24_000

    let sampleLimit: Int
    private(set) var chunks: [Chunk] = []
    private(set) var totalSamples = 0
    private(set) var droppedSamples = 0

    init(sampleLimit: Int = VoiceSampleHoldBuffer.defaultSampleLimit) {
        self.sampleLimit = max(0, sampleLimit)
    }

    var isEmpty: Bool {
        chunks.isEmpty
    }

    mutating func hold(samples: [Int16], deliveryGeneration: Int) {
        guard !samples.isEmpty, sampleLimit > 0 else { return }
        append(samples, deliveryGeneration: deliveryGeneration)
        trimOldestOverflow()
    }

    /// 按到达顺序返回全部暂存分片，并清空暂存。调用方必须在写入成功后使用返回值，
    /// 不要再次保留同一批样本，否则恢复后的第二次写入会重复同一段音频。
    mutating func drain() -> [Chunk] {
        let drained = chunks
        chunks.removeAll(keepingCapacity: true)
        totalSamples = 0
        return drained
    }

    /// 丢弃全部暂存并返回样本数。会话结束或输出释放时必须调用，避免跨会话串音。
    mutating func discard() -> Int {
        let discarded = totalSamples
        chunks.removeAll(keepingCapacity: true)
        totalSamples = 0
        return discarded
    }

    private mutating func append(_ samples: [Int16], deliveryGeneration: Int) {
        if let last = chunks.last, last.deliveryGeneration == deliveryGeneration {
            chunks[chunks.count - 1] = Chunk(
                deliveryGeneration: deliveryGeneration,
                samples: last.samples + samples
            )
        } else {
            chunks.append(Chunk(deliveryGeneration: deliveryGeneration, samples: samples))
        }
        totalSamples += samples.count
    }

    private mutating func trimOldestOverflow() {
        var overflow = totalSamples - sampleLimit
        guard overflow > 0 else { return }
        while overflow > 0, !chunks.isEmpty {
            let head = chunks[0]
            if head.samples.count <= overflow {
                overflow -= head.samples.count
                totalSamples -= head.samples.count
                droppedSamples += head.samples.count
                chunks.removeFirst()
            } else {
                chunks[0] = Chunk(
                    deliveryGeneration: head.deliveryGeneration,
                    samples: Array(head.samples[overflow...])
                )
                totalSamples -= overflow
                droppedSamples += overflow
                overflow = 0
            }
        }
    }
}
