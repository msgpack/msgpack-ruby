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
end

