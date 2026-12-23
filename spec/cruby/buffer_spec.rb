require 'spec_helper'
require 'random_compat'

require 'stringio'
if defined?(Encoding)
  Encoding.default_external = 'ASCII-8BIT'
end

describe Buffer do
  STATIC_EXAMPLES = {}
  STATIC_EXAMPLES[:empty01] = ''
  STATIC_EXAMPLES[:empty02] = ''
  STATIC_EXAMPLES[:copy01] = 'short'
  STATIC_EXAMPLES[:copy02] = 'short'*2
  STATIC_EXAMPLES[:ref01] = 'short'*128
  STATIC_EXAMPLES[:ref02] = 'short'*128*2
  STATIC_EXAMPLES[:ref03] = 'a'*((1024*1024+2)*2)
  STATIC_EXAMPLES[:refcopy01] = 'short'*128
  STATIC_EXAMPLES[:expand01] = 'short'*1024
  STATIC_EXAMPLES[:expand02] = 'short'*(127+1024)
  STATIC_EXAMPLES[:offset01] = 'ort'+'short'
  STATIC_EXAMPLES[:offset02] = 'ort'+'short'*127
  STATIC_EXAMPLES[:offset03] = 'ort'+'short'*(126+1024)

  if ''.respond_to?(:force_encoding)
    STATIC_EXAMPLES.each_value {|v| v.force_encoding('ASCII-8BIT') }
  end
  STATIC_EXAMPLES.each_value {|v| v.freeze }

  r = Random.new
  random_seed = r.seed
  puts "buffer random seed: 0x#{random_seed.to_s(16)}"

  let :random_cases_examples do
    r = Random.new(random_seed)
    cases = {}
    examples = {}

    10.times do |i|
      b = Buffer.new
      s = r.bytes(0)
      r.rand(3).times do
        n = r.rand(1024*1400)
        x = r.bytes(n)
        s << x
        b << x
      end
      r.rand(2).times do
        n = r.rand(1024*1400)
        b.read(n)
        s.slice!(0, n)
      end
      key = :"random#{"%02d" % i}"
      cases[key] = b
      examples[key] = s
    end

    [cases, examples]
  end

  let :static_cases do
    map = {}
    map[:empty01] = empty01
    map[:empty02] = empty02
    map[:copy01] = copy01
    map[:copy02] = copy02
    map[:ref01] = ref01
    map[:ref02] = ref02
    map[:ref03] = ref03
    map[:refcopy01] = refcopy01
    map[:expand01] = expand01
    map[:expand02] = expand02
    map[:offset01] = offset01
    map[:offset02] = offset02
    map[:offset03] = offset03
    map
  end

  let :static_examples do
    STATIC_EXAMPLES
  end

  let :random_cases do
    random_cases_examples[0]
  end

  let :random_examples do
    random_cases_examples[1]
  end

  let :cases do
    static_cases.merge(random_cases)
  end

  let :examples do
    static_examples.merge(random_examples)
  end

  let :case_keys do
    examples.keys
  end

  let :empty01 do
    Buffer.new
  end

  let :empty02 do
    b = Buffer.new
    b << 'a'
    b.read_all(1)
    b
  end

  let :copy01 do
    # one copy chunk
    b = Buffer.new
    b << 'short'
    b
  end

  let :copy02 do
    # one copy chunk
    b = Buffer.new
    b << 'short'
    b << 'short'
    b
  end

  let :expand02 do
    # one copy chunk / expanded
    b = Buffer.new
    1024.times do
      b << 'short'
    end
    b
  end

  let :ref01 do
    # one reference chunk
    b = Buffer.new
    b << 'short'*128
    b.to_s
    b
  end

  let :ref02 do
    # two reference chunks
    b = Buffer.new
    b << 'short'*128
    b.to_s
    b << 'short'*128
    b.to_a
    b
  end

  let :ref03 do
    # two reference chunks
    b = Buffer.new
    b << 'a'*(1024*1024+2)
    b << 'a'*(1024*1024+2)
    b
  end

  let :refcopy01 do
    # one reference chunk + one copy chunk
    b = Buffer.new
    b << 'short'*127
    b.to_s
    b << 'short'
    b
  end

  let :expand01 do
    # one copy chunk / expanded
    b = Buffer.new
    1024.times do
      b << 'short'
    end
    b
  end

  let :expand02 do
    # one reference chunk + one copy chunk / expanded
    b = Buffer.new
    b << 'short'*127
    b.to_s
    1024.times do
      b << 'short'
    end
    b
  end

  let :offset01 do
    # one copy chunk / offset
    b = Buffer.new
    b << 'short'
    b << 'short'
    b.skip(2)
    b
  end

  let :offset02 do
    # one reference chunk / offset
    b = Buffer.new
    b << 'short'*127
    b.to_s
    b.skip(2)
    b << 'short'
    b
  end

  let :offset03 do
    # one reference chunk / offset + one copy chunk / expanded
    b = Buffer.new
    b << 'short'*127
    b.to_s
    1024.times do
      b << 'short'
    end
    b.skip(2)
    b
  end

  it 'empty?' do
    empty01.empty?.should == true
    empty02.empty?.should == true
  end

  it 'size' do
    case_keys.each {|k|
      cases[k].size.should == examples[k].size
    }
  end

  it 'short write increments size' do
    case_keys.each {|k|
      sz = examples[k].size
      10.times do |i|
        cases[k].write 'short'
        sz += 'short'.size
        cases[k].size.should == sz
      end
    }
  end

  it 'read with limit decrements size' do
    case_keys.each {|k|
      sz = examples[k].size
      next if sz < 2

      cases[k].read(1).should == examples[k][0,1]
      sz -= 1
      cases[k].size.should == sz

      cases[k].read(1).should == examples[k][1,1]
      sz -= 1
      cases[k].size.should == sz
    }
  end

  it 'read_all with limit decrements size' do
    case_keys.each {|k|
      sz = examples[k].size
      next if sz < 2

      cases[k].read_all(1).should == examples[k][0,1]
      sz -= 1
      cases[k].size.should == sz

      cases[k].read_all(1).should == examples[k][1,1]
      sz -= 1
      cases[k].size.should == sz
    }
  end

  it 'skip decrements size' do
    case_keys.each {|k|
      sz = examples[k].size
      next if sz < 2

      cases[k].skip(1).should == 1
      sz -= 1
      cases[k].size.should == sz

      cases[k].skip(1).should == 1
      sz -= 1
      cases[k].size.should == sz
    }
  end

  it 'skip_all decrements size' do
    case_keys.each {|k|
      sz = examples[k].size
      next if sz < 2

      cases[k].skip_all(1)
      sz -= 1
      cases[k].size.should == sz

      cases[k].skip_all(1)
      sz -= 1
      cases[k].size.should == sz
    }
  end

  it 'read_all against insufficient buffer raises EOFError and consumes nothing' do
    case_keys.each {|k|
      sz = examples[k].size
      lambda {
        cases[k].read_all(sz+1)
      }.should raise_error(EOFError)
      cases[k].size.should == sz
    }
  end

  it 'skip_all against insufficient buffer raises EOFError and consumes nothing' do
    case_keys.each {|k|
      sz = examples[k].size
      lambda {
        cases[k].skip_all(sz+1)
      }.should raise_error(EOFError)
      cases[k].size.should == sz
    }
  end

  it 'read against insufficient buffer consumes all buffer or return nil' do
    case_keys.each {|k|
      sz = examples[k].size
      if sz == 0
        cases[k].read(sz+1).should == nil
      else
        cases[k].read(sz+1).should == examples[k]
      end
      cases[k].size.should == 0
    }
  end

  it 'skip against insufficient buffer consumes all buffer' do
    case_keys.each {|k|
      sz = examples[k].size
      cases[k].skip(sz+1).should == examples[k].size
      cases[k].size.should == 0
    }
  end

  it 'read with no arguments consumes all buffer and returns string and do not return nil' do
    case_keys.each {|k|
      cases[k].read_all.should == examples[k]
      cases[k].size.should == 0
    }
  end

  it 'read_all with no arguments consumes all buffer and returns string' do
    case_keys.each {|k|
      cases[k].read_all.should == examples[k]
      cases[k].size.should == 0
    }
  end

  it 'to_s returns a string and consume nothing' do
    case_keys.each {|k|
      cases[k].to_s.should == examples[k]
      cases[k].size.should == examples[k].size
    }
  end

  it 'to_s and modify' do
    case_keys.each {|k|
      s = cases[k].to_s
      s << 'x'
      cases[k].to_s.should == examples[k]
    }
  end

  it 'big write and modify reference' do
    big2 = "a" * (1024*1024 + 2)

    case_keys.each {|k|
      big1 = "a" * (1024*1024 + 2)
      cases[k].write(big1)
      big1 << 'x'
      cases[k].read.should == examples[k] + big2
    }
  end

  it 'big write -> short write' do
    big1 = "a" * (1024*1024 + 2)

    case_keys.each {|k|
      sz = examples[k].size

      cases[k].write big1
      cases[k].size.should == sz + big1.size

      cases[k].write("c")
      cases[k].size.should == sz + big1.size + 1

      cases[k].read_all.should == examples[k] + big1 + "c"
      cases[k].size.should == 0
      cases[k].empty?.should == true
    }
  end

  it 'big write 2'do
    big1 = "a" * (1024*1024 + 2)
    big2 = "b" * (1024*1024 + 2)

    case_keys.each {|k|
      sz = examples[k].size

      cases[k].write big1
      cases[k].write big2
      cases[k].size.should == sz + big1.size + big2.size

      cases[k].read_all(sz + big1.size).should == examples[k] + big1
      cases[k].size.should == big2.size

      cases[k].read.should == big2
      cases[k].size.should == 0
      cases[k].empty?.should == true
    }
  end

  it 'read 0' do
    case_keys.each {|k|
      cases[k].read(0).should == ''
      cases[k].read.should == examples[k]
    }
  end

  it 'skip 0' do
    case_keys.each {|k|
      cases[k].skip(0).should == 0
      cases[k].read.should == examples[k]
    }
  end

  it 'read_all 0' do
    case_keys.each {|k|
      cases[k].read_all(0).should == ''
      cases[k].read_all.should == examples[k]
    }
  end

  it 'skip_all 0' do
    case_keys.each {|k|
      cases[k].skip_all(0)
      cases[k].read_all.should == examples[k]
    }
  end

  it 'write_to' do
    case_keys.each {|k|
      sio = StringIO.new
      cases[k].write_to(sio).should == examples[k].size
      cases[k].size.should == 0
      sio.string.should == examples[k]
    }
  end

  it 'random read/write' do
    r = Random.new(random_seed)
    s = r.bytes(0)
    b = Buffer.new

    10.times {
      # write
      r.rand(4).times do
        n = r.rand(1024*1400)
        x = r.bytes(n)
        s << x
        b.write(x)
      end

      # read
      r.rand(3).times do
        n = r.rand(1024*1400)
        ex = s.slice!(0, n)
        ex = nil if ex.empty?
        x = b.read(n)
        x.size == ex.size if x != nil
        x.should == ex
        b.size.should == s.size
      end
    }
  end

  it 'random read_all/write' do
    r = Random.new(random_seed)
    s = r.bytes(0)
    b = Buffer.new

    10.times {
      # write
      r.rand(4).times do
        n = r.rand(1024*1400)
        x = r.bytes(n)
        s << x
        b.write(x)
      end

      # read_all
      r.rand(3).times do
        n = r.rand(1024*1400)
        begin
          x = b.read_all(n)
          ex = s.slice!(0, n)
          x.size == n
          x.should == ex
          b.size.should == s.size
        rescue EOFError
          b.size.should == s.size
          b.read.should == s
          s.clear
          break
        end
      end
    }
  end

  it 'random skip write' do
    r = Random.new(random_seed)
    s = r.bytes(0)
    b = Buffer.new

    10.times {
      # write
      r.rand(4).times do
        n = r.rand(1024*1400)
        x = r.bytes(n)
        s << x
        b.write(x)
      end

      # skip
      r.rand(3).times do
        n = r.rand(1024*1400)
        ex = s.slice!(0, n)
        b.skip(n).should == ex.size
        b.size.should == s.size
      end
    }
  end

  it 'random skip_all write' do
    r = Random.new(random_seed)
    s = r.bytes(0)
    b = Buffer.new

    10.times {
      # write
      r.rand(4).times do
        n = r.rand(1024*1400)
        x = r.bytes(n)
        s << x
        b.write(x)
      end

      # skip_all
      r.rand(3).times do
        n = r.rand(1024*1400)
        begin
          b.skip_all(n)
          s.slice!(0, n)
          b.size.should == s.size
        ensure EOFError
          b.size.should == s.size
          b.read.should == s
          s.clear
          break
        end
      end
    }
  end

  it "defines a function for ObjectSpace.memsize_of" do
    skip "JRuby doesn't support ObjectSpace.memsize_of" if IS_JRUBY

    buffer = MessagePack::Buffer.new
    empty_size = ObjectSpace.memsize_of(buffer)
    expect(empty_size).to be < 400
    10.times do
      buffer << "a" * 500
    end
    memsize = ObjectSpace.memsize_of(buffer)
    expect(memsize).to be > empty_size
    buffer.read(10)
    expect(ObjectSpace.memsize_of(buffer)).to be == memsize
    buffer.read_all
    expect(ObjectSpace.memsize_of(buffer)).to be == empty_size
  end

  it "doesn't keep bytes already read when it is never fully drained" do
    skip "JRuby doesn't support ObjectSpace.memsize_of" if IS_JRUBY

    buffer = Buffer.new
    buffer.write("a" * 5000)
    data = "b" * 32_768
    out = +""

    64.times do
      buffer.write(data)
      buffer.read(data.bytesize, out)
    end
    buffer.size.should == 5000
    expect(ObjectSpace.memsize_of(buffer)).to be < 256 * 1024
  end

  it "keeps unread and newly written bytes when moving them to the front of the chunk" do
    buffer = Buffer.new
    buffer.write("a" * 5000)
    buffer.read(4999)
    buffer.write("b" * 4000)
    buffer.read(4000)
    buffer.write("c" * 1000)
    buffer.to_a.should == ["b" + "c" * 1000]
  end

  it "rejects lengths that are not non-negative integers" do
    buffer = Buffer.new
    buffer << "abc"

    [:skip, :skip_all, :read, :read_all].each do |method|
      lambda { buffer.public_send(method, -1) }.should raise_error(ArgumentError)
      lambda { buffer.public_send(method, "1") }.should raise_error(TypeError)
      lambda { buffer.public_send(method, 1 << 64) }.should raise_error(RangeError)
    end
    [:skip, :skip_all, :read_all].each do |method|
      lambda { buffer.public_send(method, nil) }.should raise_error(TypeError)
    end

    buffer.read.should == "abc"
  end

  it "reads everything when #read is given a nil length" do
    buffer = Buffer.new
    buffer << "abc"
    buffer.read(nil).should == "abc"

    buffer << "def"
    out = +""
    buffer.read(nil, out).should equal(out)
    out.should == "def"
  end

  it "doesn't allow #dup or #clone" do
    expect(subject).to_not respond_to :dup
    expect(subject).to_not respond_to :clone
  end

  it "doesn't crash when marking an uninitialized buffer" do
    stress = GC.stress
    begin
      GC.stress = true

      MessagePack::Buffer.new
    ensure
      GC.stress = stress
    end
  end

  it "properly reset the arenas" do
    b1 = MessagePack::Buffer.new(nil, write_reference_threshold: 256)
    b1.write('M' * 1000)
    b1.write('A' * 200)
    b1.write('N' * 1000)
    b1.clear
    b1.write('C' * 128)

    secret = ('_' * 200) + ('ABCD' * 32) + ('_' * 400)
    b2 = MessagePack::Buffer.new(nil, write_reference_threshold: 4096)
    b2.write(secret)

    expect(b1.read_all).to eq(('C' * 128).b)
  end

  it "stays usable after a write fails to allocate memory" do
    skip "requires procfs" unless File.readable?("/proc/self/status")
    skip "allocates memory through the VM" if IS_TRUFFLERUBY

    buffer = Buffer.new(write_reference_threshold: 1 << 40)
    buffer.write("a" * 100)
    data = "\0" * (1 << 30)

    limits = Process.getrlimit(:AS)
    vm_size = File.read("/proc/self/status")[/VmSize:\s+(\d+)/, 1].to_i * 1024
    begin
      Process.setrlimit(:AS, [vm_size + (1 << 29), limits.last].min, limits.last)
      expect { buffer.write(data) }.to raise_error(NoMemoryError)
    ensure
      Process.setrlimit(:AS, *limits)
    end

    buffer.size.should == 100
    buffer.write("c" * 100)
    buffer.read(100).should == "a" * 100
    Buffer.new.write("b" * 100)
    buffer.read.should == "c" * 100
  end

  it "stays usable after the page pool fails to grow" do
    skip "requires procfs" unless File.readable?("/proc/self/status")
    skip "allocates memory through the VM" if IS_TRUFFLERUBY
    skip "valgrind needs memory in the child process" if ENV["RUBY_MEMCHECK_RUNNING"]

    # A fresh process has little free heap memory, so the allocation of new pages fails.
    script = <<~'RUBY'
      require "msgpack"
      buffers = Array.new(1024) { MessagePack::Buffer.new }
      page = "a" * 4096
      limits = Process.getrlimit(:AS)
      vm_size = File.read("/proc/self/status")[/VmSize:\s+(\d+)/, 1].to_i * 1024
      Process.setrlimit(:AS, [vm_size + 96 * 1024, limits.last].min, limits.last)
      failed = buffers.find do |buffer|
        begin
          buffer.write(page)
          false
        rescue NoMemoryError
          true
        end
      end
      Process.setrlimit(:AS, *limits)
      if failed
        failed.write(page)
        print failed.read == page
      else
        print "no failure"
      end
    RUBY
    lib = File.expand_path("../../lib", __dir__)
    output = IO.popen([RbConfig.ruby, "-I", lib, "-e", script], &:read)
    skip "the page pool never failed to grow" if output == "no failure"
    output.should == "true"
  end

  it "doesn't use freed pages when GC runs while the page pool grows" do
    skip "allocates memory through the VM" if IS_TRUFFLERUBY

    # The last 32 pages are kept because they are not in the array of the pool yet.
    # With other pages, the result depends on the order in which GC frees buffers.
    script = <<~'RUBY'
      require "msgpack"
      data = ->(i) { i.to_s.rjust(6, "0") * 600 }
      write = ->(i) { MessagePack::Buffer.new.tap { |buffer| buffer.write(data.call(i)) } }

      GC.disable
      kept = []
      dropped = []
      288.times { |i| (i < 256 ? dropped : kept) << write.call(i) }
      last = MessagePack::Buffer.new
      last_data = data.call(288)
      dropped.clear

      GC.enable
      GC.stress = true
      last.write(last_data)
      GC.stress = false

      kept << last
      kept.concat((289...600).map(&write))
      exit kept.each_with_index.all? { |buffer, i| buffer.to_s == data.call(i + 256) }
    RUBY
    lib = File.expand_path("../../lib", __dir__)
    # IO.popen can hang here on Ruby 3.0 after an earlier spec raised NoMemoryError.
    system(RbConfig.ruby, "-I", lib, "-e", script).should == true
  end

  it "keeps an rmem page alive while a later chunk still points into it" do
    threshold = 1024
    long = 'L' * (threshold * 2)

    b1 = MessagePack::Buffer.new(nil, write_reference_threshold: threshold)
    b1.write('a' * 100)  # first rmem page
    b1.write(long)       # written by reference
    b1.write('b' * 10)   # second rmem page, left mostly unused
    b1.write(long)       # reclaims the unused part of that page
    b1.write('c' * 50)   # carved out of the reclaimed part
    b1.read(100 + long.bytesize + 10 + long.bytesize)

    # the pool must not hand that page to anyone else while b1 still reads from it
    others = 6.times.map do |i|
      b = MessagePack::Buffer.new
      b.write(('A'.ord + i).chr * 4000)
      b
    end

    expect(b1.read_all).to eq(('c' * 50).b)
    expect(others.size).to eq(6)
  end

  it "does not carve a new chunk out of an rmem page it already released" do
    threshold = 1024
    long = 'L' * (threshold * 2)

    b1 = MessagePack::Buffer.new(nil, write_reference_threshold: threshold)
    b1.write('a' * 100)
    b1.write(long)
    b1.write('b' * 10)
    b1.write(long)                     # reclaims the unused part of the page
    b1.read(100 + long.bytesize + 10)  # releases that very page
    b1.write('d' * 50)                 # must not be carved out of it

    others = 6.times.map do |i|
      b = MessagePack::Buffer.new
      b.write(('a'.ord + i).chr * 4000)
      b
    end

    expect(b1.read_all).to eq((long + ('d' * 50)).b)
    expect(others.size).to eq(6)
  end
end
