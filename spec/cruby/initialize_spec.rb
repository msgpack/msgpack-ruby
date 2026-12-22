require 'spec_helper'
require 'stringio'

describe "allocate without initialize" do
  describe MessagePack::Packer do
    it 'raises NoMethodError instead of crashing when writing an unknown object' do
      expect { described_class.allocate.write(Object.new) }.to raise_error(NoMethodError)
      expect { described_class.allocate.freeze.write(Object.new) }.to raise_error(NoMethodError)
    end

    it 'writes core type subclasses and custom to_msgpack objects' do
      str_sub = Class.new(String)
      ary_sub = Class.new(Array)
      hash_sub = Class.new(Hash)
      custom = Class.new do
        def to_msgpack(pk)
          pk.write(1)
        end
      end

      expect(described_class.allocate.write(str_sub.new("a")).to_str).to eq(MessagePack.pack("a"))
      expect(described_class.allocate.write(ary_sub.new([1])).to_str).to eq(MessagePack.pack([1]))
      expect(described_class.allocate.write(hash_sub.new).to_str).to eq(MessagePack.pack({}))
      expect(described_class.allocate.write(custom.new).to_str).to eq(MessagePack.pack(1))
    end

    it 'allows register_type and writes registered objects' do
      custom = Struct.new(:value)
      packer = described_class.allocate
      packer.register_type(0x01, custom) { |obj| obj.value }

      expect(packer.registered_types.size).to eq(1)
      expect(packer.write(custom.new("ok")).to_str).to eq("\xD5\x01ok".b)
    end
  end

  describe MessagePack::Factory do
    it 'supports dup, freeze.dup, and pool' do
      expect(described_class.allocate.dup.registered_types).to eq([])
      expect(described_class.allocate.freeze.dup.registered_types).to eq([])

      pool = described_class.allocate.pool
      expect(pool.load(pool.dump(1))).to eq(1)
    end

    it 'allows register_type for custom classes and Symbol' do
      custom = Struct.new(:value)
      factory = described_class.allocate
      factory.register_type(0x01, custom, packer: ->(obj) { obj.value }, unpacker: ->(data) { custom.new(data) })
      expect(factory.load(factory.dump(custom.new("ok")))).to eq(custom.new("ok"))

      sym_factory = described_class.allocate
      sym_factory.register_type(0x02, Symbol)
      expect(sym_factory.load(sym_factory.dump(:hi))).to eq(:hi)
    end
  end

  it 'Unpacker reads data' do
    unpacker = MessagePack::Unpacker.allocate
    unpacker.feed(MessagePack.pack([1, "a"]))
    expect(unpacker.read).to eq([1, "a"])
  end

  it 'Buffer reads and writes' do
    buffer = MessagePack::Buffer.allocate
    buffer << "abc"
    expect(buffer.read_all).to eq("abc")
  end
end

describe "initialize called twice" do
  describe MessagePack::Packer do
    it 'keeps registered types' do
      custom = Struct.new(:value)
      packer = described_class.new
      packer.register_type(0x01, custom) { |obj| obj.value }
      packer.send(:initialize)

      expect(packer.write(custom.new("ok")).to_str).to eq("\xD5\x01ok".b)
    end

    it 'keeps the factory registry of a factory packer' do
      factory = MessagePack::Factory.new
      factory.register_type(0x00, Symbol)
      packer = factory.packer
      packer.send(:initialize)

      expect(packer.write(:a).to_str).to eq("\xD4\x00a".b)
    end

    it 'resets options that are not passed again' do
      packer = described_class.new(compatibility_mode: true)
      packer.send(:initialize)
      expect(packer.compatibility_mode?).to eq(false)
    end

    it 'keeps returning the same buffer object' do
      packer = described_class.new
      buffer = packer.buffer
      io = StringIO.new
      packer.send(:initialize, io)

      expect(packer.buffer).to equal(buffer)
      packer.write(1).flush
      expect(io.string).to eq("\x01".b)
    end

    it 'raises FrozenError when frozen' do
      packer = described_class.new.freeze
      expect { packer.send(:initialize, StringIO.new) }.to raise_error(FrozenError)
    end
  end

  describe MessagePack::Unpacker do
    it 'resets options that are not passed again' do
      unpacker = described_class.new(symbolize_keys: true, freeze: true, allow_unknown_ext: true, key_cache: true)
      unpacker.send(:initialize)

      expect(unpacker.symbolize_keys?).to eq(false)
      expect(unpacker.freeze?).to eq(false)
      expect(unpacker.allow_unknown_ext?).to eq(false)
      unpacker.feed(MessagePack.pack("a" => 1))
      expect(unpacker.read).to eq("a" => 1)
    end

    it 'keeps returning the same buffer object' do
      unpacker = described_class.new
      buffer = unpacker.buffer
      unpacker.send(:initialize, StringIO.new(MessagePack.pack(1)))

      expect(unpacker.buffer).to equal(buffer)
      expect(unpacker.read).to eq(1)
    end

    it 'keeps the factory registry of a factory unpacker' do
      factory = MessagePack::Factory.new
      factory.register_type(0x00, Symbol)
      unpacker = factory.unpacker
      unpacker.send(:initialize)
      unpacker.feed("\xD4\x00a".b)

      expect(unpacker.read).to eq(:a)
    end

    it 'raises FrozenError when frozen' do
      unpacker = described_class.new.freeze
      expect { unpacker.send(:initialize, symbolize_keys: true) }.to raise_error(FrozenError)
      expect(unpacker.symbolize_keys?).to eq(false)
    end
  end

  describe MessagePack::Factory do
    it 'keeps registered types, including Symbol' do
      factory = described_class.new
      factory.register_type(0x00, Symbol)
      factory.send(:initialize)

      expect(factory.dump(:a)).to eq("\xD4\x00a".b)
      expect(factory.load(factory.dump(:a))).to eq(:a)
    end

    it 'raises FrozenError when frozen' do
      factory = described_class.new
      factory.register_type(0x00, Symbol)
      factory.freeze

      expect { factory.send(:initialize) }.to raise_error(FrozenError)
      expect(factory.dump(:a)).to eq("\xD4\x00a".b)
    end
  end

  describe MessagePack::Buffer do
    let(:io_class) do
      Class.new(StringIO) do
        attr_reader :requested_sizes

        def readpartial(size, *args)
          (@requested_sizes ||= []) << size
          super
        end
      end
    end

    it 'resets options that are not passed again' do
      buffer = described_class.new(io_buffer_size: 1024 * 1024)
      io = io_class.new("abc")
      buffer.send(:initialize, io)
      buffer.read_all

      expect(io.requested_sizes.first).to eq(32 * 1024)
    end

    it 'raises FrozenError when frozen' do
      buffer = described_class.new.freeze
      expect { buffer.send(:initialize, StringIO.new) }.to raise_error(FrozenError)
    end
  end
end
