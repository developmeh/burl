module PlantUML::PDF
  # A PDF file: numbered objects, a cross-reference table and a trailer
  # (ISO 32000-1 §7.5). Streams are written uncompressed: compressing
  # would need zlib, a C library, and the shard links none of its own
  # (plan 318's ruling L keeps PNG free of it the same way).
  class Document
    @objects = [] of Bytes

    # Reserves an object number, to be filled later with `set`.
    def reserve : Int32
      @objects << Bytes.empty
      @objects.size
    end

    def add(body : String) : Int32
      add(body.to_slice)
    end

    def add(body : Bytes) : Int32
      @objects << body
      @objects.size
    end

    def set(number : Int32, body : String) : Nil
      @objects[number - 1] = body.to_slice
    end

    # A stream object: `dict` without its brackets, then the data.
    def stream(dict : String, data : Bytes) : Int32
      io = IO::Memory.new
      io << "<< " << dict << (dict.empty? ? "" : " ") << "/Length " << data.size << " >>\nstream\n"
      io.write(data)
      io << "\nendstream"
      add(io.to_slice)
    end

    def bytes(root : Int32) : Bytes
      io = IO::Memory.new
      io << "%PDF-1.7\n%"
      io.write(Bytes[0xE2, 0xE3, 0xCF, 0xD3]) # binary marker (§7.5.2)
      io << '\n'
      offsets = @objects.map_with_index do |body, i|
        at = io.pos
        io << (i + 1) << " 0 obj\n"
        io.write(body)
        io << "\nendobj\n"
        at
      end
      xref = io.pos
      io << "xref\n0 " << (@objects.size + 1) << "\n0000000000 65535 f \n"
      offsets.each { |o| io << o.to_s.rjust(10, '0') << " 00000 n \n" }
      io << "trailer\n<< /Size " << (@objects.size + 1) << " /Root " << root << " 0 R >>\n"
      io << "startxref\n" << xref << "\n%%EOF\n"
      io.to_slice
    end
  end
end
