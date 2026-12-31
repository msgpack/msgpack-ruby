/*
 * MessagePack for Ruby
 *
 * Copyright (C) 2008-2013 Sadayuki Furuhashi
 *
 *    Licensed under the Apache License, Version 2.0 (the "License");
 *    you may not use this file except in compliance with the License.
 *    You may obtain a copy of the License at
 *
 *        http://www.apache.org/licenses/LICENSE-2.0
 *
 *    Unless required by applicable law or agreed to in writing, software
 *    distributed under the License is distributed on an "AS IS" BASIS,
 *    WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 *    See the License for the specific language governing permissions and
 *    limitations under the License.
 */

#include "compat.h"
#include "ruby.h"
#include "packer.h"
#include "packer_class.h"
#include "buffer_class.h"
#include "factory_class.h"

VALUE cMessagePack_Packer;

static ID s_to_msgpack;
static ID s_write;

static VALUE sym_compatibility_mode;

//static VALUE s_packer_value;
//static msgpack_packer_t* s_packer;

static void Packer_free(void *ptr)
{
    msgpack_packer_t* pk = ptr;
    if(pk == NULL) {
        return;
    }
    msgpack_packer_ext_registry_destroy(&pk->ext_registry);
    msgpack_packer_destroy(pk);
    xfree(pk);
}

static void Packer_mark(void *ptr)
{
    msgpack_packer_t* pk = ptr;
    msgpack_buffer_mark(pk);
    msgpack_packer_mark(pk);
    msgpack_packer_ext_registry_mark(&pk->ext_registry);
}

static size_t Packer_memsize(const void *ptr)
{
    const msgpack_packer_t* pk = ptr;
    return sizeof(msgpack_packer_t) + msgpack_buffer_memsize(&pk->buffer);
}

const rb_data_type_t packer_data_type = {
    .wrap_struct_name = "msgpack:packer",
    .function = {
        .dmark = Packer_mark,
        .dfree = Packer_free,
        .dsize = Packer_memsize,
    },
    .flags = RUBY_TYPED_FREE_IMMEDIATELY
};


VALUE MessagePack_Packer_alloc(VALUE klass)
{
    msgpack_packer_t* pk;
    VALUE self = TypedData_Make_Struct(klass, msgpack_packer_t, &packer_data_type, pk);
    msgpack_packer_init(pk);
    msgpack_packer_set_to_msgpack_method(pk, s_to_msgpack, self);
    return self;
}

VALUE MessagePack_Packer_initialize(int argc, VALUE* argv, VALUE self)
{
    if(argc > 2) {
        rb_raise(rb_eArgError, "wrong number of arguments (%d for 0..2)", argc);
    }

    VALUE io = Qnil;
    VALUE options = Qnil;

    if(argc >= 1) {
        io = argv[0];
    }

    if(argc == 2) {
        options = argv[1];
    }

    if (options == Qnil && rb_type(io) == T_HASH) {
        options = io;
        io = Qnil;
    }

    if(options != Qnil) {
        Check_Type(options, T_HASH);
    }

    rb_check_frozen(self);
    msgpack_packer_t *pk = MessagePack_Packer_get(self);

    MessagePack_Buffer_set_options(PACKER_BUFFER_(pk), io, options);
    msgpack_packer_set_compat(pk, options != Qnil && RTEST(rb_hash_aref(options, sym_compatibility_mode)));

    return self;
}

static VALUE Packer_compatibility_mode_p(VALUE self)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    return pk->compatibility_mode ? Qtrue : Qfalse;
}

static VALUE Packer_buffer(VALUE self)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    if (!RTEST(pk->buffer_ref)) {
        pk->buffer_ref = MessagePack_Buffer_wrap(PACKER_BUFFER_(pk), self);
    }
    return pk->buffer_ref;
}

typedef struct packer_write_args_t packer_write_args_t;
struct packer_write_args_t {
    msgpack_packer_t* pk;
    void (*write)(msgpack_packer_t* pk, VALUE v);
    VALUE v;
};

static VALUE packer_write_body(VALUE value)
{
    packer_write_args_t* args = (packer_write_args_t*)value;
    args->write(args->pk, args->v);
    return Qnil;
}

/* The header of a container is written before its elements, so an exception
 * would leave a container that takes in whatever is written next. */
static void packer_call_or_rollback(msgpack_packer_t* pk, VALUE (*body)(VALUE args), VALUE args)
{
    if(msgpack_buffer_has_io(PACKER_BUFFER_(pk))) {
        /* Flush earlier values now, so that a later flush always includes a
         * part of this value. Every packer write starts with at most 9 bytes. */
        msgpack_buffer_ensure_writable(PACKER_BUFFER_(pk), 9);
    }

    msgpack_buffer_position_t position = msgpack_buffer_end_position(PACKER_BUFFER_(pk));
    int state = 0;

    rb_protect(body, args, &state);
    if(state) {
        msgpack_buffer_rollback(PACKER_BUFFER_(pk), position);
        rb_jump_tag(state);
    }
}

static void packer_write_or_rollback(msgpack_packer_t* pk, void (*write)(msgpack_packer_t* pk, VALUE v), VALUE v)
{
    packer_write_args_t args = { pk, write, v };
    packer_call_or_rollback(pk, packer_write_body, (VALUE)&args);
}

/* A scalar can only fail halfway when making room for its body calls io.write */
static void packer_write_scalar(msgpack_packer_t* pk, void (*write)(msgpack_packer_t* pk, VALUE v), VALUE v)
{
    if(msgpack_buffer_has_io(PACKER_BUFFER_(pk))) {
        packer_write_or_rollback(pk, write, v);
    } else {
        write(pk, v);
    }
}

typedef struct packer_write_ext_args_t packer_write_ext_args_t;
struct packer_write_ext_args_t {
    msgpack_packer_t* pk;
    int ext_type;
    VALUE payload;
};

static VALUE packer_write_ext_body(VALUE value)
{
    packer_write_ext_args_t* args = (packer_write_ext_args_t*)value;
    msgpack_packer_write_ext(args->pk, args->ext_type, args->payload);
    return Qnil;
}

static void packer_write_ext_or_rollback(msgpack_packer_t* pk, int ext_type, VALUE payload)
{
    packer_write_ext_args_t args = { pk, ext_type, payload };
    packer_call_or_rollback(pk, packer_write_ext_body, (VALUE)&args);
}

static VALUE Packer_write(VALUE self, VALUE v)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);

    if(RB_SPECIAL_CONST_P(v) || RB_TYPE_P(v, T_STRING) || RB_TYPE_P(v, T_SYMBOL) || RB_TYPE_P(v, T_FLOAT) || RB_TYPE_P(v, T_BIGNUM)) {
        packer_write_scalar(pk, msgpack_packer_write_value, v);
    } else {
        packer_write_or_rollback(pk, msgpack_packer_write_value, v);
    }
    return self;
}

static VALUE Packer_write_nil(VALUE self)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    msgpack_packer_write_nil(pk);
    return self;
}

static VALUE Packer_write_true(VALUE self)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    msgpack_packer_write_true(pk);
    return self;
}

static VALUE Packer_write_false(VALUE self)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    msgpack_packer_write_false(pk);
    return self;
}

static VALUE Packer_write_float(VALUE self, VALUE obj)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    msgpack_packer_write_float_value(pk, obj);
    return self;
}

static VALUE Packer_write_string(VALUE self, VALUE obj)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    Check_Type(obj, T_STRING);
    packer_write_scalar(pk, msgpack_packer_write_string_value, obj);
    return self;
}

static void packer_write_bin_value(msgpack_packer_t* pk, VALUE obj)
{
    unsigned int len = msgpack_packer_string_length(obj);
    if(RB_UNLIKELY(pk->compatibility_mode)) {
        msgpack_packer_write_raw_header(pk, len);
    } else {
        msgpack_packer_write_bin_header(pk, len);
    }
    msgpack_buffer_append_string(PACKER_BUFFER_(pk), obj);
}

static VALUE Packer_write_bin(VALUE self, VALUE obj)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    Check_Type(obj, T_STRING);

    packer_write_scalar(pk, packer_write_bin_value, obj);
    return self;
}

static VALUE Packer_write_array(VALUE self, VALUE obj)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    Check_Type(obj, T_ARRAY);
    packer_write_or_rollback(pk, msgpack_packer_write_array_value, obj);
    return self;
}

static VALUE Packer_write_hash(VALUE self, VALUE obj)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    Check_Type(obj, T_HASH);
    packer_write_or_rollback(pk, msgpack_packer_write_hash_value, obj);
    return self;
}

static VALUE Packer_write_symbol(VALUE self, VALUE obj)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    Check_Type(obj, T_SYMBOL);
    packer_write_scalar(pk, msgpack_packer_write_symbol_value, obj);
    return self;
}

static VALUE Packer_write_int(VALUE self, VALUE obj)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);

    if (FIXNUM_P(obj)) {
        msgpack_packer_write_fixnum_value(pk, obj);
    } else {
        Check_Type(obj, T_BIGNUM);
        packer_write_scalar(pk, msgpack_packer_write_bignum_value, obj);
    }
    return self;
}

static VALUE Packer_write_extension(VALUE self, VALUE obj)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    Check_Type(obj, T_STRUCT);

    VALUE rb_ext_type = RSTRUCT_GET(obj, 0);
    if(!RB_TYPE_P(rb_ext_type, T_FIXNUM)) {
        rb_raise(rb_eRangeError, "integer %"PRIsVALUE" too big to convert to `signed char'", rb_ext_type);
    }

    int ext_type = FIX2INT(rb_ext_type);
    if(ext_type < -128 || ext_type > 127) {
        rb_raise(rb_eRangeError, "integer %d too big to convert to `signed char'", ext_type);
    }
    VALUE payload = RSTRUCT_GET(obj, 1);
    StringValue(payload);
    packer_write_ext_or_rollback(pk, ext_type, payload);

    return self;
}

static unsigned int Packer_header_size(VALUE n)
{
    long long size = NUM2LL(n);
    if(size < 0) {
        rb_raise(rb_eRangeError, "integer %lld too small to convert to `unsigned int'", size);
    }
    if(size > UINT_MAX) {
        rb_raise(rb_eRangeError, "integer %lld too big to convert to `unsigned int'", size);
    }
    return (unsigned int)size;
}

static VALUE Packer_write_array_header(VALUE self, VALUE n)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    msgpack_packer_write_array_header(pk, Packer_header_size(n));
    return self;
}

static VALUE Packer_write_map_header(VALUE self, VALUE n)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    msgpack_packer_write_map_header(pk, Packer_header_size(n));
    return self;
}

static VALUE Packer_write_bin_header(VALUE self, VALUE n)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    msgpack_packer_write_bin_header(pk, Packer_header_size(n));
    return self;
}

static VALUE Packer_write_float32(VALUE self, VALUE numeric)
{
    if(!rb_obj_is_kind_of(numeric, rb_cNumeric)) {
      rb_raise(rb_eArgError, "Expected numeric");
    }

    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    msgpack_packer_write_float(pk, (float)rb_num2dbl(numeric));
    return self;
}

static VALUE Packer_write_ext(VALUE self, VALUE type, VALUE data)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    int ext_type = NUM2INT(type);
    if(ext_type < -128 || ext_type > 127) {
        rb_raise(rb_eRangeError, "integer %d too big to convert to `signed char'", ext_type);
    }
    StringValue(data);
    packer_write_ext_or_rollback(pk, ext_type, data);
    return self;
}

static VALUE Packer_flush(VALUE self)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    msgpack_buffer_flush(PACKER_BUFFER_(pk));
    return self;
}

static VALUE Packer_reset(VALUE self)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    msgpack_buffer_clear(PACKER_BUFFER_(pk));
    return Qnil;
}

static VALUE Packer_size(VALUE self)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    size_t size = msgpack_buffer_all_readable_size(PACKER_BUFFER_(pk));
    return SIZET2NUM(size);
}

static VALUE Packer_empty_p(VALUE self)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    if(msgpack_buffer_top_readable_size(PACKER_BUFFER_(pk)) == 0) {
        return Qtrue;
    } else {
        return Qfalse;
    }
}

static VALUE Packer_to_str(VALUE self)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    return msgpack_buffer_all_as_string(PACKER_BUFFER_(pk));
}

static VALUE Packer_to_a(VALUE self)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    return msgpack_buffer_all_as_string_array(PACKER_BUFFER_(pk));
}

static VALUE Packer_write_to(VALUE self, VALUE io)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    size_t sz = msgpack_buffer_flush_to_io(PACKER_BUFFER_(pk), io, s_write, true);
    return SIZET2NUM(sz);
}

static VALUE Packer_registered_types_internal(VALUE self)
{
    msgpack_packer_t *pk = MessagePack_Packer_get(self);
    if (RTEST(pk->ext_registry.hash)) {
        return rb_hash_dup(pk->ext_registry.hash);
    }
    return rb_hash_new();
}

static VALUE Packer_register_type_internal(VALUE self, VALUE rb_ext_type, VALUE ext_module, VALUE proc)
{
    if (OBJ_FROZEN(self)) {
        rb_raise(rb_eFrozenError, "can't modify frozen MessagePack::Packer");
    }

    msgpack_packer_t *pk = MessagePack_Packer_get(self);

    int ext_type = NUM2INT(rb_ext_type);
    if(ext_type < -128 || ext_type > 127) {
        rb_raise(rb_eRangeError, "integer %d too big to convert to `signed char'", ext_type);
    }

    if (!rb_obj_is_proc(proc)) {
        rb_raise(rb_eTypeError, "wrong argument type %"PRIsVALUE" (expected Proc)", rb_obj_class(proc));
    }

    msgpack_packer_ext_registry_put(self, &pk->ext_registry, ext_module, ext_type, 0, proc);

    if (ext_module == rb_cSymbol) {
        pk->has_symbol_ext_type = true;
    }

    return Qnil;
}

VALUE Packer_full_pack(VALUE self)
{
    VALUE retval;

    msgpack_packer_t *pk = MessagePack_Packer_get(self);

    if(msgpack_buffer_has_io(PACKER_BUFFER_(pk))) {
        msgpack_buffer_flush(PACKER_BUFFER_(pk));
        retval = Qnil;
    } else {
        retval = msgpack_buffer_all_as_string(PACKER_BUFFER_(pk));
    }

    msgpack_buffer_clear(PACKER_BUFFER_(pk)); /* to free rmem before GC */

    return retval;
}

void MessagePack_Packer_module_init(VALUE mMessagePack)
{
    s_to_msgpack = rb_intern("to_msgpack");
    s_write = rb_intern("write");

    sym_compatibility_mode = ID2SYM(rb_intern("compatibility_mode"));
    cMessagePack_Packer = rb_define_class_under(mMessagePack, "Packer", rb_cObject);

    rb_define_alloc_func(cMessagePack_Packer, MessagePack_Packer_alloc);

    rb_define_method(cMessagePack_Packer, "initialize", MessagePack_Packer_initialize, -1);
    rb_define_method(cMessagePack_Packer, "compatibility_mode?", Packer_compatibility_mode_p, 0);
    rb_define_method(cMessagePack_Packer, "buffer", Packer_buffer, 0);
    rb_define_method(cMessagePack_Packer, "write", Packer_write, 1);
    rb_define_alias(cMessagePack_Packer, "pack", "write");
    rb_define_method(cMessagePack_Packer, "write_nil", Packer_write_nil, 0);
    rb_define_method(cMessagePack_Packer, "write_true", Packer_write_true, 0);
    rb_define_method(cMessagePack_Packer, "write_false", Packer_write_false, 0);
    rb_define_method(cMessagePack_Packer, "write_float", Packer_write_float, 1);
    rb_define_method(cMessagePack_Packer, "write_string", Packer_write_string, 1);
    rb_define_method(cMessagePack_Packer, "write_bin", Packer_write_bin, 1);
    rb_define_method(cMessagePack_Packer, "write_array", Packer_write_array, 1);
    rb_define_method(cMessagePack_Packer, "write_hash", Packer_write_hash, 1);
    rb_define_method(cMessagePack_Packer, "write_symbol", Packer_write_symbol, 1);
    rb_define_method(cMessagePack_Packer, "write_int", Packer_write_int, 1);
    rb_define_method(cMessagePack_Packer, "write_extension", Packer_write_extension, 1);
    rb_define_method(cMessagePack_Packer, "write_array_header", Packer_write_array_header, 1);
    rb_define_method(cMessagePack_Packer, "write_map_header", Packer_write_map_header, 1);
    rb_define_method(cMessagePack_Packer, "write_bin_header", Packer_write_bin_header, 1);
    rb_define_method(cMessagePack_Packer, "write_ext", Packer_write_ext, 2);
    rb_define_method(cMessagePack_Packer, "write_float32", Packer_write_float32, 1);
    rb_define_method(cMessagePack_Packer, "flush", Packer_flush, 0);

    /* delegation methods */
    rb_define_method(cMessagePack_Packer, "reset", Packer_reset, 0);
    rb_define_alias(cMessagePack_Packer, "clear", "reset");
    rb_define_method(cMessagePack_Packer, "size", Packer_size, 0);
    rb_define_method(cMessagePack_Packer, "empty?", Packer_empty_p, 0);
    rb_define_method(cMessagePack_Packer, "write_to", Packer_write_to, 1);
    rb_define_method(cMessagePack_Packer, "to_str", Packer_to_str, 0);
    rb_define_alias(cMessagePack_Packer, "to_s", "to_str");
    rb_define_method(cMessagePack_Packer, "to_a", Packer_to_a, 0);

    rb_define_private_method(cMessagePack_Packer, "registered_types_internal", Packer_registered_types_internal, 0);
    rb_define_private_method(cMessagePack_Packer, "register_type_internal", Packer_register_type_internal, 3);

    rb_define_method(cMessagePack_Packer, "full_pack", Packer_full_pack, 0);
}
