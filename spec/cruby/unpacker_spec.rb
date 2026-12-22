# encoding: ascii-8bit
require 'spec_helper'

describe Unpacker do
  let :unpacker do
    Unpacker.new
  end

  let :packer do
    Packer.new
  end

  it 'skip_nil succeeds' do
    unpacker.feed("\xc0*")
    unpacker.skip_nil.should == true
    unpacker.unpack.should == 42
  end

  it 'skip_nil fails' do
    unpacker.feed("\x90")
    unpacker.skip_nil.should == false
  end

  it 'skip skips objects' do
    packer.write(1)
    packer.write(2)
    packer.write(3)
    packer.write(4)
    packer.write(5)

    unpacker = Unpacker.new
    unpacker.feed(packer.to_s)

    unpacker.read.should == 1
    unpacker.skip
    unpacker.read.should == 3
    unpacker.skip
    unpacker.read.should == 5
  end

  it 'skip raises EOFError' do
    lambda {
      unpacker.skip
    }.should raise_error(EOFError)
  end

  it 'skip resumes after EOFError once more data is fed' do
    unpacker.feed([1, 2, 3].to_msgpack.byteslice(0, 2))
    lambda {
      unpacker.skip
    }.should raise_error(EOFError)

    unpacker.feed([2, 3, 4].map(&:to_msgpack).join)
    unpacker.skip
    unpacker.read.should == 4
  end

  it 'read starts over after an error other than EOFError' do
    unpacker.feed("\x91".b * 128)
    lambda {
      unpacker.read
    }.should raise_error(EOFError)

    unpacker.feed("\x91".b)
    lambda {
      unpacker.read
    }.should raise_error(MessagePack::StackError)

    unpacker.feed("\x05".b)
    unpacker.read.should == 5
  end

  it 'skip_nil raises EOFError' do
    lambda {
      unpacker.skip_nil
    }.should raise_error(EOFError)
  end

  it 'skip raises level stack too deep error' do
    512.times { packer.write_array_header(1) }
    packer.write(nil)

    unpacker = Unpacker.new
    unpacker.feed(packer.to_s)
    lambda {
      unpacker.skip
    }.should raise_error(MessagePack::StackError)
  end

  it 'skip raises invalid byte error' do
    unpacker.feed("\xc1")
    lambda {
      unpacker.skip
    }.should raise_error(MessagePack::MalformedFormatError)
  end

  [false, true].each do |symbolize_keys|
    context "with key_cache: true, symbolize_keys: #{symbolize_keys}" do
      let(:unpacker) { Unpacker.new(key_cache: true, symbolize_keys: symbolize_keys) }

      it 'unpacks short and long keys' do
        # Binary keys don't use the cache.
        keys = [1, 54, 55, 56, 300].flat_map { |size| ["a" * size, "b" * size] }
        keys.each { |key| key.force_encoding(Encoding::UTF_8) }
        keys.map!(&:to_sym) if symbolize_keys
        object = keys.each_with_index.to_h

        3.times { unpacker.feed(object.to_msgpack).read.should == object }
      end

      it 'unpacks an empty key at the end of the buffer' do
        objects = []
        ["\x81\xa0", "\x01"].each { |data| unpacker.feed_each(data) { |object| objects << object } }

        objects.should == [{ (symbolize_keys ? :"" : "") => 1 }]
      end

      it 'returns the same object for repeated keys' do
        [55, 56].each do |size|
          key = ("a" * size).force_encoding(Encoding::UTF_8)
          first, second = unpacker.feed([{ key => 1 }, { key => 1 }].to_msgpack).read.map { |hash| hash.keys.first }
          first.should equal(second)
        end
      end

      it "doesn't keep long keys" do
        size = 12_345
        60.times { |i| unpacker.feed({ i.to_s.ljust(size, "k") => 1 }.to_msgpack).read }
        3.times { GC.start }

        ObjectSpace.each_object(String).count { |string| string.bytesize == size }.should < 30
      end
    end
  end

  it 'skip_nil keeps invalid byte' do
    unpacker.feed("\xc1\x01")
    unpacker.skip_nil.should == false
    lambda {
      unpacker.read
    }.should raise_error(MessagePack::MalformedFormatError)
  end

  it 'read_array_header keeps invalid byte' do
    unpacker.feed("\xc1\x01")
    lambda {
      unpacker.read_array_header
    }.should raise_error(MessagePack::UnpackError)
    lambda {
      unpacker.read
    }.should raise_error(MessagePack::MalformedFormatError)
  end

  it 'read_map_header keeps invalid byte' do
    unpacker.feed("\xc1\x01")
    lambda {
      unpacker.read_map_header
    }.should raise_error(MessagePack::UnpackError)
    lambda {
      unpacker.read
    }.should raise_error(MessagePack::MalformedFormatError)
  end

  it 'copies small fed pieces instead of keeping a chunk for each' do
    data = MessagePack.pack(Array.new(1_000) { |i| i })
    (0...data.bytesize).step(3) { |i| unpacker.feed(data.byteslice(i, 3)) }
    unpacker.buffer.to_a.size.should < 10
    unpacker.read.should == Array.new(1_000) { |i| i }
  end

  it 'does not reserve more memory for more nested headers' do
    skip "ObjectSpace.reachable_objects_from needs CRuby" unless RUBY_ENGINE == 'ruby'

    padding = "\x01" * 70_000
    [["\xdc\xff\xff", Array], ["\xde\xff\xff\x01", Hash]].each do |header, type|
      reserved = lambda do |depth|
        unpacker = Unpacker.new
        unpacker.feed(header * depth + padding)
        expect { unpacker.read }.to raise_error(EOFError)

        # The containers that are not complete are only referenced by the unpacker's stack.
        containers = ObjectSpace.reachable_objects_from(unpacker).grep(type)
        containers.size.should be >= depth - 1
        empty = ObjectSpace.memsize_of(type.new)
        containers.sum { |container| ObjectSpace.memsize_of(container) - empty }
      end

      reserved.call(100).should <= reserved.call(3) * 1.5
    end
  end

  it 'does not reserve extra memory for a complete array in nested containers' do
    skip "ObjectSpace.memsize_of needs CRuby" unless RUBY_ENGINE == 'ruby'

    array = Array.new(16_384, 1)
    size = ObjectSpace.memsize_of(unpacker.feed(array.to_msgpack).read)

    12.times do
      array = [array, *Array.new(100, 0)]
      nested = unpacker.feed(array.to_msgpack).read
      nested = nested.first while nested.first.is_a?(Array)
      ObjectSpace.memsize_of(nested).should == size
    end
  end
end
