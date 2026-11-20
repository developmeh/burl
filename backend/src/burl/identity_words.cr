require "base64"

module Burl
  module Identity
    # The words a person reads out to compare two machines' keys while
    # linking them (plan 411, ID1-LINK; REVIEW 1163 moved the words here).
    #
    # **The word list is BIP-39's English list**, 2048 words, copied byte
    # for byte from python-mnemonic 0.21 (MIT): `bip39_english.txt`,
    # SHA-256 `2f5eed53a4727b4bf8880d8f3f199efc90e58503646d9ff8eff3a2ed3b24dbda`.
    # It is fixed for good, because every copy of every burl must spell one
    # key with the same words. The spec checks the list's hash, so no edit
    # to it can pass unnoticed.
    #
    # Each word is the next 11 bits of the digest the fingerprint spells
    # (its 32 bytes after "SHA256:", which are the key's SHA-256; NOT a
    # hash of the fingerprint's text), first byte first, most significant
    # bit first, the way BIP-39 reads its entropy. A key gets five
    # words, 55 bits (REVIEW 1555, item 4): at three, 33 bits, someone able
    # to put a key in your file could make keys until one matched in hours.
    module Words
      LIST = {{ read_file("#{__DIR__}/bip39_english.txt") }}.lines

      BITS = 11

      COUNT = 5

      # The words for `fingerprint` (`SHA256:` and 43 unpadded base64
      # characters), joined as the frames spell them: "maple . river .
      # seven . lamp . orbit". Nil for anything else.
      def self.for(fingerprint : String, count : Int32 = COUNT) : String?
        list(fingerprint, count).try(&.join(" . "))
      end

      def self.list(fingerprint : String, count : Int32 = COUNT) : Array(String)?
        return nil unless fingerprint.starts_with?("SHA256:")
        digest = begin
          Base64.decode(fingerprint.lchop("SHA256:"))
        rescue Base64::Error
          return nil
        end
        return nil unless digest.size == 32 && count * BITS <= digest.size * 8
        Array.new(count) do |i|
          index = 0
          BITS.times do |b|
            bit = i * BITS + b
            index = (index << 1) | ((digest[bit // 8] >> (7 - bit % 8)) & 1)
          end
          LIST[index]
        end
      end
    end
  end
end
