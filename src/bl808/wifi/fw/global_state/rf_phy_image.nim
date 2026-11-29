## Pack the three PHY word tables together at compile time.
import std/tables
import ../../../blerfdata as radioTables

type PhyWordDictionary = object
  words: seq[uint32]
  prefixes: seq[uint32]
  highHalves: seq[uint16]

func phyWordDictionary(words: seq[uint32]): PhyWordDictionary =
  var wordCounts = toCountTable(words)
  wordCounts.sort()
  for word, count in wordCounts:
    if count < 3 or result.words.len == 128: break
    result.words.add(word)
  var highCounts: CountTable[uint16]
  for word in words:
    if word notin result.words: highCounts.inc(uint16(word shr 16))
  highCounts.sort()
  for high, count in highCounts:
    if count < 2 or result.highHalves.len == 127: break
    result.highHalves.add(high)

  # A frequent 24-bit prefix takes one payload byte instead of two. Score it
  # against the halfword/literal encoding, including the dictionary word.
  var prefixScores: CountTable[uint32]
  for word in words:
    if word notin result.words:
      prefixScores.inc(word shr 8,
        if uint16(word shr 16) in result.highHalves: 1 else: 3)
  prefixScores.sort()
  for prefix, score in prefixScores:
    if score <= 4 or result.prefixes.len + result.highHalves.len == 127: break
    result.prefixes.add(prefix)

  # Prefix words no longer need their high-half entries if no other word uses
  # them. Rebuild the halfword dictionary from the remaining literals.
  result.highHalves.setLen(0)
  highCounts.clear()
  for word in words:
    if word notin result.words and (word shr 8) notin result.prefixes:
      highCounts.inc(uint16(word shr 16))
  highCounts.sort()
  for high, count in highCounts:
    if count < 2 or result.prefixes.len + result.highHalves.len == 127: break
    result.highHalves.add(high)

func packPhyWords(words: openArray[uint32]; dictionary: PhyWordDictionary): seq[uint8] =
  for word in words:
    let index = dictionary.words.find(word)
    if index >= 0:
      result.add(index.uint8)
    else:
      let prefix = dictionary.prefixes.find(word shr 8)
      if prefix >= 0:
        result.add((128 + prefix).uint8)
        result.add(uint8(word))
      else:
        let high = dictionary.highHalves.find(uint16(word shr 16))
        result.add(if high < 0: 255'u8 else:
          (128 + dictionary.prefixes.len + high).uint8)
        result.add(uint8(word and 255))
        result.add(uint8((word shr 8) and 255))
        if high < 0:
          result.add(uint8((word shr 16) and 255))
          result.add(uint8(word shr 24))

const
  Bl808PhyLdpcWords = 190
  NativeLdpcWords = radioTables.BleLdpcMem[0 ..< Bl808PhyLdpcWords]
  PhyDictionary = phyWordDictionary(@WifiAgcPrefix & @(radioTables.BleAgcMemPrefix) & NativeLdpcWords)

template fixedPhyField(valuesExpr, elementType: untyped): untyped =
  block:
    const values = valuesExpr
    var data: array[values.len, elementType]
    for index, value in values:
      data[index] = value
    data

const
  PhyWords = fixedPhyField(PhyDictionary.words, uint32)
  PhyPrefixes = fixedPhyField(PhyDictionary.prefixes, uint32)
  PhyHighHalves = fixedPhyField(PhyDictionary.highHalves, uint16)

template fixedPhyCode(words: untyped): untyped =
  block:
    const packed = packPhyWords(words, PhyDictionary)
    var code: array[packed.len, uint8]
    for index, value in packed:
      code[index] = value
    code

const
  PackedLegacyAgc = fixedPhyCode(WifiAgcPrefix)
  PackedBl808Agc = fixedPhyCode(radioTables.BleAgcMemPrefix)
  PackedBl808Ldpc = fixedPhyCode(NativeLdpcWords)

func nextPhyWord(code: openArray[uint8]; pos: var int): uint32 {.inline.} =
  # A tag selects a complete word, a shared high half, or a four-byte literal.
  let tag = code[pos]
  inc pos
  if tag < 128: return PhyWords[tag]
  if tag.int < 128 + PhyPrefixes.len:
    let low = code[pos]
    inc pos
    return (PhyPrefixes[tag.int - 128] shl 8) or low.uint32
  let low = code[pos].uint32 or (code[pos + 1].uint32 shl 8)
  pos += 2
  let high = if tag == 255:
    let literal = code[pos].uint32 or (code[pos + 1].uint32 shl 8)
    pos += 2
    literal
  else:
    PhyHighHalves[tag.int - 128 - PhyPrefixes.len].uint32
  (high shl 16) or low

static:
  doAssert PhyPrefixes.len + PhyHighHalves.len <= 127
  template checkImage(words, code: untyped) =
    block:
      var pos = 0
      for word in words:
        doAssert nextPhyWord(code, pos) == word
      doAssert pos == code.len
  checkImage(WifiAgcPrefix, PackedLegacyAgc)
  checkImage(radioTables.BleAgcMemPrefix, PackedBl808Agc)
  checkImage(NativeLdpcWords, PackedBl808Ldpc)

proc writePackedPhyWords(destination: ptr uint32; code: openArray[uint8];
                         count: int) {.noinline.} =
  let words = cast[ptr UncheckedArray[uint32]](destination)
  var pos = 0
  for index in 0 ..< count:
    volatileStore(addr words[index], nextPhyWord(code, pos))
