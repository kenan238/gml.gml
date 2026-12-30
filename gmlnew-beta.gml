// gml.gml -- GML lexer, tokenizer, parser, compiler, and VM
// Should be pretty accurate.
// by kenan238 (github.com/kenan238, kenan238 on discord) -- Feel free to contact.
/*
=========================================================================================================
================================================ METHODS ================================================
=========================================================================================================

-> gml_init()
   Initializes gml.gml, must be called before anything.

-> gml_parse(code, macros = {})
   Tokenizes and parses GML source, returning a gmlAST or gmlError.
   
-> gml_compile(AST, compiler_options = undefined)
   Compiles the AST into a final compiled program, which is ready to run in a VM.
   compiler_options can optionally be a new gmlCompilerOptions(...).
   
-> new gmlCompilerOptions(blacklist = undefined)
   A constructor which can be passed into the aforementioned gml_compile(...).
   It provides the compiler with directives on how to build the final program.
   For now, all it can take in is an optional new gmlBlacklist(), which carries over
   into the actual runtime.
   
-> new gmlBlacklist()
   A constructor which can be passed into the gmlCompilerOptions. It tells the compiler AND the VM which
   functions to prevent from being called, and which objects to prevent from being accessed.
   -> .Add(asset_name)
      Tells the blacklist to add this script/object with that name to the blacklist.
   Contains more methods, but they aren't user-facing.

-> new gmlVM(compiled_program, self_env = undefined, other_env = undefined)
   The actual VM constructor which takes in the compiled program returned from gml_compile,
   and optionally, a "self" and "other" to run inside of. When left empty, it runs on an empty struct.
   The blacklist carries over here, as it has been infused into the program by the compiler for safety.
   -> .Dispose()
      Frees itself up from memory.
   
   
=========================================================================================================
================================================ EXAMPLES ===============================================
=========================================================================================================

gml_init() // MUST BE CALLED AT THE START!!!!!!!!!!!!



// Minimal example:
var parsed = gml_parse("return 'Hello!';")
var c = gml_compile(parsed)
var vm = new gmlVM(c)
trace(vm.Run()) // Hello!
vm.Dispose() // Frees up resources



// Blacklist example:
var blacklist = new gmlBlacklist()
blacklist.Add("trace")

// The blacklist can both be enforced at runtime, AND at compile time.
// If it is obvious, for example, the compiler can catch it early:
var parsed = gml_parse("trace('This one is obvious')")
var c = gml_compile(parsed, new gmlCompilerOptions(blacklist)) // thrown exception: Compiler has blacklisted a constant ahead-of-time
var vm = new gmlVM(c)
vm.Run()
vm.Dispose()

// Or else, if its sneakily camouflaged, it'll have to be caught at runtime:
var parsed = gml_parse("script_execute(asset_get_index('tra' + 'ce'), 'Hehe...')")
var c = gml_compile(parsed, new gmlCompilerOptions(blacklist))
var vm = new gmlVM(c)
vm.Run() // thrown exception: gml.gml runtime caught exception: Attempted to call blacklisted function.
vm.Dispose()

*/


// !!! DEV TODO !!!
// ??= eager side effects
// Pushvar wastes time also holding pushscript's job, this is information already known at compile time but due to a lack of a proper Scan pass we dont know all scripts until after emission. and im NOT hacking this in
// array oob indexing scales it

#region utilities

#region character stuff
function ch_is_numeric(ch)
{
	var o = ord(ch)
	return o >= ord("0") && o <= ord("9")
}

function ch_is_octal(ch)
{
	var o = ord(ch)
	return o >= ord("0") && o <= ord("7")
}

function ch_is_alpha(c)
{
    if c == "_"
        return true
    
    var o = ord(c);
    if o >= ord("a") && o <= ord("z")
        return true;
    if o >= ord("A") && o <= ord("Z")
        return true;
    return false;
}

function ch_is_alphanumeric(c)
{
	return ch_is_numeric(c) || ch_is_alpha(c)
}

function ch_is_hex(c)
{
    var o = ord(c);
    
    // a-f range
    if o >= ord("a") && o <= ord("f")
        return true;
    if o >= ord("A") && o <= ord("F")
        return true;
    
    return ch_is_numeric(c)
}
#endregion

function gml_util_struct_copy(from, to)
{
    var names = struct_get_names(from)
    for (var i = 0; i < array_length(names); i++)
    {
        var na = names[i]
        var va = from[$ na];
        to[$ na] = va;
    }
}

function struct_map(struct, predicate)
{
	var names = struct_get_names(struct)
	for (var i = 0; i < array_length(names); i++)
	{
		var name = names[i]
		struct[$ name] = predicate(struct[$ name])
	}
	
	return struct;
}

function array_extend(array, elements)
{
    if !is_array(elements)
        elements = [elements]
    
    for (var i = 0; i < array_length(elements); ++i)
        array_push(array, elements[i])
}

function array_slice(array, top, tail)
{
	var cpy = []
	array_copy(cpy, 0, array, top, tail - top)
	return cpy;
}

function trace()
{
    var sb = ""
    for (var i = 0; i < argument_count; i++)
        sb += string(argument[i])
        
	show_debug_message(sb)
    
    return argument[0];
}

function is_equal(a)
{
    for (var i = 1; i < argument_count; i++)
    {
        if (argument[i] == a)
            return true;
    }
    
    return false;
}
#macro is is_equal
#endregion

// don't pollute global
function __gml_global() {} __gml_global();
#macro __gml __gml_global

function gml_init()
{
	__gml_init_constants()
}

enum token_type
{
	open_paren,
	close_paren,
	number,
	
    plus,
	minus,
	multiply,
	divide,
	modulo,
	bit_lshift,
	bit_rshift,
    nullcoalesce,
    
    increment, 
    decrement, 
    
    v_and, 
    v_or, 
    v_xor, 
    v_negate, 
	
    text, 
	
    open_bracket, 
	close_bracket, 
	
    comma, 
	dot, 
	symbol, 
	equal, 
	func, 
	
    open_brace, 
	close_brace, 
	
    k_if, 
	k_else, 
	k_while, 
	k_for, 
    k_repeat, 
    k_return, 
    k_exit,
    k_new, 
    k_constructor,
    k_enum,
    
    k_continue, 
    k_break, 
    k_throw, 
    k_try, 
    k_catch, 
    
    k_switch, 
    k_case, 
    k_default, 
    
    k_var, 
    k_static, 
    k_with, 
    k_do,
    k_until,
    k_globalvar,
    k_finally,
    k_then, 
    k_delete, 
	
    semicolon, 
    qmark,
    dollar,
    at,
    hash,
	
    b_equal, 
	b_nequal, 
    plus_equal, 
    minus_equal, 
    times_equal, 
    divide_equal,
    or_equal,
    and_equal,
    xor_equal,
    modulo_equal,
    
    nullcoalesce_equal,
	
    biggerthan, 
	lessthan, 
	
    b_biggereq, 
	b_lesseq, 
	
    negate, 
	b_and, 
    b_or, 
    
    colon, 
    
    eof 
}

function gmlBlacklist() constructor
{
	self.blacklist = {};
	self.blacklist_numeric = {};
	
	// is this blacklist actually useful?
	self.is_fruitful = false;
	
	static Add = function (asset_name)
	{
		var asset = asset_get_index(asset_name)
		if !script_exists(asset) && !object_exists(asset)
			throw $"Can only blacklist scripts or objects. Supplied: {asset_name}"
		
		// look them up by asset name since using numerical IDs might conflict with real constants
		// (WE LOVE GAMEMAKER IN THIS HOUSE!!!! HAHAHAHHAAHHAHAAHAHAHAHAHAHAHAHAHAHAAHAHAHAHAHAHAHAHAHAHHAAHAHAHHAHAHAAHAH)
		self.blacklist[$ asset_name] = true;
		
		// however sometimes we want to aggressively blacklist, when we're 100% sure that numerical IDs are beign used as assets
		struct_set(self.blacklist_numeric, int64(asset), true)
		self.is_fruitful = true;
	}
	
	// When we are SURE that a value is going to be used as an asset
	static IsAllowedAggressive = function (value)
	{
		if is_method(value)
			value = method_get_index(value)
		if is_handle(value) || is_real(value) || is_int32(value)
			value = int64(value)
		return !struct_exists(self.blacklist_numeric, value)
	}
	
	static IsAllowed = function (asset)
	{
		// gml get builtin only resolves into handles
		if !is_handle(asset)
			return true;
			
		// only index by name since numerical IDs could be confused with constants
		if script_exists(asset) && struct_exists(self.blacklist, script_get_name(asset))
			return false;
		if object_exists(asset) && struct_exists(self.blacklist, object_get_name(asset))
			return false;
			
		return true;
	}
}

#region tokenizer

#macro __args_toarray  var _args = []; for (var i = 0; i < argument_count; i++) array_push(_args, argument[i])
#macro __args_toarray1 var _args = []; for (var i = 1; i < argument_count; i++) array_push(_args, argument[i])

function gml_token_name(type)
{
    switch (type)
    {
        case token_type.open_paren: return "open_paren"; break;
        case token_type.close_paren: return "close_paren"; break;
        case token_type.number: return "number"; break;
        case token_type.plus: return "plus"; break;
        case token_type.minus: return "minus"; break;
        case token_type.multiply: return "multiply"; break;
        case token_type.divide: return "divide"; break;
        case token_type.modulo: return "modulo"; break;
        case token_type.bit_lshift: return "bit_lshift"; break;
        case token_type.bit_rshift: return "bit_rshift"; break;
        case token_type.nullcoalesce: return "nullcoalesce"; break;
        case token_type.increment: return "increment"; break;
        case token_type.decrement: return "decrement"; break;
        case token_type.v_and: return "v_and"; break;
        case token_type.v_or: return "v_or"; break;
        case token_type.v_xor: return "v_xor"; break;
        case token_type.v_negate: return "v_negate"; break;
        case token_type.text: return "text"; break;
        case token_type.open_bracket: return "open_bracket"; break;
        case token_type.close_bracket: return "close_bracket"; break;
        case token_type.comma: return "comma"; break;
        case token_type.dot: return "dot"; break;
        case token_type.symbol: return "symbol"; break;
        case token_type.equal: return "equal"; break;
        case token_type.func: return "func"; break;
        case token_type.open_brace: return "open_brace"; break;
        case token_type.close_brace: return "close_brace"; break;
        case token_type.k_if: return "k_if"; break;
        case token_type.k_else: return "k_else"; break;
        case token_type.k_while: return "k_while"; break;
        case token_type.k_for: return "k_for"; break;
        case token_type.k_repeat: return "k_repeat"; break;
        case token_type.k_return: return "k_return"; break;
        case token_type.k_exit: return "k_exit"; break;
        case token_type.k_new: return "k_new"; break;
        case token_type.k_constructor: return "k_constructor"; break;
        case token_type.k_enum: return "k_enum"; break;
        case token_type.k_continue: return "k_continue"; break;
        case token_type.k_break: return "k_break"; break;
        case token_type.k_throw: return "k_throw"; break;
        case token_type.k_try: return "k_try"; break;
        case token_type.k_catch: return "k_catch"; break;
        case token_type.k_switch: return "k_switch"; break;
        case token_type.k_case: return "k_case"; break;
        case token_type.k_default: return "k_default"; break;
        case token_type.k_var: return "k_var"; break;
        case token_type.k_static: return "k_static"; break;
        case token_type.k_with: return "k_with"; break;
        case token_type.k_do: return "k_do"; break;
        case token_type.k_until: return "k_until"; break;
        case token_type.semicolon: return "semicolon"; break;
        case token_type.qmark: return "qmark"; break;
        case token_type.dollar: return "dollar"; break;
        case token_type.at: return "at"; break;
        case token_type.hash: return "hash"; break;
        case token_type.b_equal: return "b_equal"; break;
        case token_type.b_nequal: return "b_nequal"; break;
        case token_type.plus_equal: return "plus_equal"; break;
        case token_type.minus_equal: return "minus_equal"; break;
        case token_type.biggerthan: return "biggerthan"; break;
        case token_type.lessthan: return "lessthan"; break;
        case token_type.b_biggereq: return "b_biggereq"; break;
        case token_type.b_lesseq: return "b_lesseq"; break;
        case token_type.negate: return "negate"; break;
        case token_type.b_and: return "b_and"; break;
        case token_type.b_or: return "b_or"; break;
        case token_type.colon: return "colon"; break;
        case token_type.eof: return "eof"; break;
    }
    
    throw $"gml_token_name failed unknown type {type}"
}

function gmlStringConsumer(str) constructor
{
	// ;)
	str = string_replace_all(string_replace_all(str, "\r\n", "\n"), "\r", "") + "\n"
	
	self.buf = buffer_create(string_length(str), buffer_grow, 1)
	buffer_seek(self.buf, buffer_seek_start, 0)
	buffer_write(self.buf, buffer_string, str)
	
	self.backbuffer = undefined
	self.backindex = 0
	
	self.index = 0
    
    self.column = 0
    self.line = 1
	
    static Offload = function (buf)
    {
        var tempbuf = buffer_create(string_length(buf), buffer_fixed, 1)
        buffer_write(tempbuf, buffer_text, buf)
        self.SetTemporaryBuffer(tempbuf)
    }
    
    static SetTemporaryBuffer = function (tempbuf)
    {
    	self.backbuffer = self.buf;
    	self.buf = tempbuf;
    	self.backindex = self.index;
    	self.index = 0;
    }
    
    static ResetTemporaryBuffer = function ()
    {
    	buffer_delete(self.buf)
    	self.buf = self.backbuffer;
    	self.backbuffer = undefined;
    	self.index = self.backindex;
    	self.backindex = 0;
    }
    
    static ReadingTempBuffer = function ()
    {
    	return !is_undefined(self.backbuffer);
    }
    
    static At = function (idx)
    {
    	if (!self.CanRead())
    		return " "
    		
    	return chr(buffer_peek(self.buf, idx, buffer_u8))
    }
    
	static Consume = function ()
	{
		if !self.CanRead()
			throw "Unexpected end of file"
			
        self.column++
        var ch = self.At(self.index);
        self.index++;
        
        if (ch == "\n")
        {
            self.column = 0;
            self.line++;
        }
        
        if (self.ReadingTempBuffer() && !self.CanRead())
        {
        	self.ResetTemporaryBuffer();
        }
        
		return ch;
	}
    
    static GetPosition = function ()
    {
        return {
            column: self.column,
            line: self.line
        };
    }
    
    static Forward = function (len = 1)
    {
        repeat len
        {
            self.Consume();
        }
    }
    
    static ConsumeSymbol = function (symb = "")
    {
        while ch_is_alphanumeric(self.Peek())
            symb += self.Consume();
        
        return symb;
    }
	
	static Peek = function (off = 0)
	{
		return self.At(self.index + off)
	}
	
    static PeekMany = function (len = 1)
    {
        var sb = "";
        for (var i = 0; i < len; i++)
            sb += self.At(self.index + i);
        
        return sb;
    }
    
	static CanRead = function ()
	{
		return self.index < buffer_get_size(self.buf)
	}
	
	static Dispose = function ()
	{
		buffer_delete(self.buf)
	}
}

enum token_value
{
	real,
	string,
	nothing,
}

function gmlTokenizer(consumer) constructor
{
	self.consumer = consumer;
	
	self.available_tokens = ds_queue_create()
    self.macros = {};
    
	static Dispose = function ()
	{
		self.consumer.Dispose();
		ds_queue_destroy(self.available_tokens)
	}
	
	static Push = function (token)
	{
		token[2] = consumer.GetPosition()
		ds_queue_enqueue(self.available_tokens, token)
	}
	
	static TryFill = function (amount)
	{
		while amount-- > 0
		{
			var old = ds_queue_size(self.available_tokens)
			
			while (ds_queue_size(self.available_tokens) - old) == 0 && self.consumer.CanRead()
				self.ParseToken(self.consumer)
		}
	}
	
	static PopAvailable = function ()
	{
		return ds_queue_dequeue(self.available_tokens) ?? [token_type.eof, 0, { column: 0, line: 0 }]
	}
	
	static Do = function ()
	{
		self.TryFill(2)
	
		self.next_token = self.PopAvailable()
		self.next_next_token = self.PopAvailable()
	}
	
	static Depleted = function ()
	{
		return self.next_token[0] == token_type.eof;
	}
	
	static Advance = function ()
	{
		if self.Depleted()
		{
			return;
		}
		
		self.next_token = self.next_next_token
		self.TryFill(1)
		self.next_next_token = self.PopAvailable()
	}
	
	static Consume = function ()
	{
		var tok = self.next_token
		self.Advance()
		return tok;
	}
	
	static AddMacro = function (macroname, value)
	{
		self.macros[$ macroname] = value;
	}
	
	static ParseString = function (ch, type = "normal")
	{
	    var sb = ""
	    while (consumer.Peek() != ch)
	    {
	        var consumed = consumer.Consume();
	        
	        if (string_count("\n", consumed) > 0) && type != "multiline"
	            throw $"Found newline within string: {sb}"
	        else if consumed == "{" && type == "dollar"
	        {
	            self.Push([token_type.text, sb]);
	            sb = "";
	
	            // hackiest hack in town
	            self.Push([token_type.plus])
	            self.Push([token_type.symbol, "string"])
	            self.Push([token_type.open_paren])
	
	            while (consumer.Peek() != "}")
	                self.ParseToken(consumer);
	            
	            if consumer.Peek() != "}"
	                throw "No closing brace inside of dollar-string"
	        
	            consumer.Consume(); // }
	        
	            self.Push([token_type.close_paren])
	            self.Push([token_type.plus])
	            continue;
	        }
	    
	        if (consumed == "\\")
	        {
	            // escaping string
	            var esc_chr = consumer.Consume();
	            
	            switch (esc_chr)
	            {
	            case "n": consumed = "\n"; break;
	            case "r": consumed = "\r"; break;
	            case "b": consumed = "\b"; break;
	            case "f": consumed = "\f"; break;
	            case "t": consumed = "\t"; break;
	            case "v": consumed = "\v"; break;
	            case "a": consumed = "\a"; break;
	            // I don't get the difference between these 2
	            case "x": 
	                consumed = chr(self.ParseHex()); 
	                break;
	            case "u":
	                consumed = chr(self.ParseHex());
	                break;
	            
	            default:
	                if esc_chr == "0"
	                {
	                    consumed = chr(self.ParseOctal());
	                    break;
	                }
	                
	                // add the escaped char literally
	                consumed = esc_chr;
	                break;
	            }
	        }
	        
	        sb += consumed;
	    }
	        
	    if (consumer.Consume() != ch)
	        throw "Unterminated string"
	    
	    return sb;
	}

	static PatternCheck = function ()
	{
		if (argument_count % 2 != 0)
	        throw "PatternCheck fail";
	    
	    for (var i = 0; i < argument_count; i += 2)
	    {
	        var pat = argument[i], p_len = string_length(pat);
	        var tok = argument[i + 1];
	        
	        if (consumer.PeekMany(p_len) == pat)
	        {
	            consumer.Forward(p_len)
	            return tok;
	        }
	    }
	    
	    __args_toarray1
	    throw $"PatternCheck didn't match any: {_args}: {consumer.PeekMany(p_len)}";
	}
	
	static ParseNumber = function (cur = "", is_decimal_shorthand = false)
	{
		var digit = ""
		
		// .XXX decimal shorthand
		if !is_decimal_shorthand && ch_is_numeric(cur)
			digit = cur
		else
			digit = "0."
			
		while ch_is_numeric(consumer.Peek()) || consumer.Peek() == "."
			digit += consumer.Consume();
			
		return real(digit)
	}
	
	static ParseHex = function ()
	{
	    var nb = "";
	    while ch_is_hex(consumer.Peek())
	        nb += consumer.Consume();
	    
	    return real("0x" + nb);
	}
	
	static ParseColour = function ()
	{
		static max_len = 6;
		var sb = "";
	    for (var i = 0; ch_is_hex(consumer.Peek()); i++)
	    {
	    	if (i >= max_len)
	    		throw $"Too many digits for a hexadecimal colour (Max is {max_len})"
	        sb += consumer.Consume();
	    }
	    var n = real("0x" + sb);
	    // swap RR and BB bytes
		return ((n & 0xFF0000) >> 16) | (n & 0x00FF00) | ((n & 0x0000FF) << 16);
	}
	
	static ParseOctal = function ()
	{
	    var sb = "";
	    while ch_is_octal(consumer.Peek())
	        sb += consumer.Consume();
	    
	    var octal = 0, p = 0;
	    for (var i = string_length(sb); i > 0; i--)
	    {
	        var ch = real(string_char_at(sb, i))
	        var d = ch * power(8, p++)
	        octal += d;
	    }
	    
	    return octal;
	}
	
	static ParseToken = function (consumer)
	{
	    var ch = consumer.Consume();
	    
	    while ch == " "
	    	ch = consumer.Consume();
	    
		switch ch
		{
			case "(": self.Push([token_type.open_paren]); break;
			case ")": self.Push([token_type.close_paren]); break;
			case "[": self.Push([token_type.open_bracket]); break;
			case "]": self.Push([token_type.close_bracket]); break;
			case "{": self.Push([token_type.open_brace]); break;
			case "}": self.Push([token_type.close_brace]); break;
			case "!":
				if consumer.Peek() == "="
				{
					consumer.Consume();
					self.Push([token_type.b_nequal]);
					break;
				}
				self.Push([token_type.negate]);
				break;
			case "=":
				if consumer.Peek() == "="
				{
					consumer.Consume();
					self.Push([token_type.b_equal]);
					break;
				}
				self.Push([token_type.equal]); 
				break;
			case ".":
				if (ch_is_numeric(consumer.Peek()))
				{
					self.Push([ token_type.number, self.ParseNumber(ch, true) ]);
					break;
				}
				self.Push([token_type.dot]); 
				break;
			case ",": self.Push([token_type.comma]); break;
			case "+": self.Push([ self.PatternCheck("=", token_type.plus_equal, "+", token_type.increment, "", token_type.plus) ]); break;
			case "-": self.Push([ self.PatternCheck("=", token_type.minus_equal, "-", token_type.decrement, "", token_type.minus) ]); break;
			case "*": self.Push([ self.PatternCheck("=", token_type.times_equal, "", token_type.multiply) ]); break;
			case "/": 
	            if (consumer.Peek() == "/")
	            {
	                // comment
	                consumer.Consume(); // slash
	                
	                while consumer.Peek() != "\n"
	                    consumer.Consume();
	                
	                consumer.Consume(); // the newline
	                break;
	            }
	            if (consumer.Peek() == "*")
	            {
	                // multiline comment
	                consumer.Consume(); // star
	                
	                while consumer.PeekMany(2) != "*/"
	                    consumer.Consume();
	                
	                repeat 2 // star and slash
	                    consumer.Consume();
	                break;
	            }
	            self.Push([ self.PatternCheck("=", token_type.divide_equal, "", token_type.divide) ]); 
	            break;
			case "%": self.Push([ self.PatternCheck("=", token_type.modulo_equal, "", token_type.modulo) ]); break;
			case ";": self.Push([token_type.semicolon]); break;
			case ":": self.Push([ self.PatternCheck("=", token_type.equal, "", token_type.colon) ]); break;
			case "#": 
				if ch_is_hex(consumer.Peek())
				{
					var _color = self.ParseColour();
					self.Push([token_type.number, _color]);
					
					break;
				}
	            if (consumer.PeekMany(6) == "region" || consumer.PeekMany(9) == "endregion")
	            {
	                // ignore regions
	                while consumer.Peek() != "\n"
	                    consumer.Consume();
	                
	                break
	            }
	            if (consumer.PeekMany(5) == "macro")
	            {
	                consumer.Forward(5); // skip the word macro
	                
	                if (consumer.Peek() != " ")
	                    throw "Macro definition missing spacing before name"
	                
	                while consumer.Peek() == " "
	                    consumer.Consume(); // space
	                
	                var macroname = consumer.ConsumeSymbol();
	                
	                if (consumer.Peek() != " ")
	                    throw "Macro definition missing spacing after name"
	                consumer.Consume(); // space
	                
	                var macrostring = "";
	                
	                while consumer.Peek() != "\n"
	                    macrostring += consumer.Consume();
	                
	                trace($"Registered {macroname}: {macrostring}")
	                self.AddMacro(macroname, macrostring)
	                break;
	            }
	            self.Push([token_type.hash]); 
	            break;
			case "?": self.Push([ self.PatternCheck("?=", token_type.nullcoalesce_equal, "?", token_type.nullcoalesce, "", token_type.qmark) ]); break;
			
	        case "$": 
			case "@": 
	            if is(consumer.Peek(), "'", "\"")
	            {
	                var quote = consumer.Consume();
	                self.Push([token_type.text, self.ParseString(quote, ch == "@" ? "multiline" : "dollar")])
	            }
	            else
	            {
	            	if ch == "$"
	            	{
	            		// $abcd...
	            		if ch_is_hex(consumer.Peek())
	            		{
	            			var _nbr = self.ParseHex();
	            			self.Push([token_type.number, _nbr])
	            			break;
	            		}
	            		self.Push([token_type.dollar])
	            	}
	            	else
	                	self.Push([token_type.at])
	            }
	            break;
			
			case ">": 
				self.Push([ self.PatternCheck("=", token_type.b_biggereq, ">", token_type.bit_rshift, "", token_type.biggerthan) ]); 
				break;
			case "<": 
				self.Push([ self.PatternCheck("=", token_type.b_lesseq, "<", token_type.bit_lshift, ">", token_type.b_nequal, "", token_type.lessthan) ]); 
				break;
				
			case "&": 
	            self.Push([ self.PatternCheck("&", token_type.b_and, "=", token_type.and_equal, "", token_type.v_and) ]) 
				break;
	        
	        case "|":
	            self.Push([ self.PatternCheck("|", token_type.b_or, "=", token_type.or_equal, "", token_type.v_or) ])
	            break;
	        
	        case "^": self.Push([ self.PatternCheck("=", token_type.xor_equal, "", token_type.v_xor) ]) break;
	        case "~": self.Push([token_type.v_negate]) break;
	        
			case "\"":
			case "'":
	            var sb = self.ParseString(ch);
	            self.Push([token_type.text, sb])
				break;
			
			default:
				if ch_is_numeric(ch)
	            {
	                var nb = 0;
	                
	                if (ch == "0" && consumer.Peek() == "x")
	                {
                    	consumer.Consume(); // consume the x
	                    nb = self.ParseHex();
	                }
	                else
	                    nb = self.ParseNumber(ch);
	                
	                self.Push([token_type.number, nb]);
	            }
					
				if ch_is_alpha(ch)
				{
					var symb = consumer.ConsumeSymbol(ch);
	                
	                // macro handling
	                if struct_exists(self.macros, symb) && symb != "toString" // SCREW THIS ENGINE SCREW THIS ENGINE SCREW THIS ENGINE
	                {
	                    // this is a macro
	                    // fixes for toString and such
	                    var macro = self.macros[$ symb]
                    	consumer.Offload(string(macro))
                    	break;
	                }
						
					switch symb
					{
					// keywords
					case "function": self.Push([token_type.func]); break;
					case "if": self.Push([token_type.k_if]); break;
					case "else": self.Push([token_type.k_else]); break;
					case "while": self.Push([token_type.k_while]); break;
					case "for": self.Push([token_type.k_for]); break;
					case "repeat": self.Push([token_type.k_repeat]); break;
					case "new": self.Push([token_type.k_new]); break;
					case "constructor": self.Push([token_type.k_constructor]); break;
					case "var": self.Push([token_type.k_var]); break;
					case "static": self.Push([token_type.k_static]); break;
					case "return": self.Push([token_type.k_return]); break;
					case "exit": self.Push([token_type.k_exit]); break;
					case "switch": self.Push([token_type.k_switch]); break;
					case "case": self.Push([token_type.k_case]); break;
					case "default": self.Push([token_type.k_default]); break;
					case "begin": self.Push([token_type.open_brace]); break;
					case "end": self.Push([token_type.close_brace]); break;
					case "then": self.Push([token_type.k_then]) break;
					case "delete": self.Push([token_type.k_delete]) break;
					case "and": self.Push([token_type.b_and]); break;
					case "or": self.Push([token_type.b_or]); break;
					case "not": self.Push([token_type.negate]); break;
					case "div": self.Push([token_type.divide]); break;
					case "mod": self.Push([token_type.modulo]); break;
					case "continue": self.Push([token_type.k_continue]); break;
					case "break": self.Push([token_type.k_break]); break;
					case "throw": self.Push([token_type.k_throw]); break;
					case "try": self.Push([token_type.k_try]); break;
					case "catch": self.Push([token_type.k_catch]); break;
					case "with": self.Push([token_type.k_with]); break;
					case "do": self.Push([token_type.k_do]); break;
					case "until": self.Push([token_type.k_until]); break;
					case "enum": self.Push([token_type.k_enum]); break;
					case "globalvar": self.Push([token_type.k_globalvar]); break;
					case "finally": self.Push([token_type.k_finally]); break;
	                
					default:
						self.Push([token_type.symbol, symb]);
						break
					}
				}
				break;
		} 
	}

}
#endregion

#region AST node definitions
function gmlNode() constructor 
{
    self.pos = __gml.last_tokenpos;
    
    static Fold = function ()
    {
    	return self;
    }
    
    static Compile = function (compiler, a, b, c, d, e, f)
    {
    	compiler.asm.EmitDebugHint(self.pos.line, self.pos.column)
    	return self._Compile(compiler, a, b, c, d, e, f);
    }
    
    static _Compile = function (compiler, a, b, c, d, e, f)
    {
    	// ...
    }
    
    static Traverse = function (visitor)
    {
    	static walk = function (value)
    	{
    		// prevent inception
    		if is_struct(value) && variable_instance_get(value, "inside")
    			return;
    			
    		if (!visitor(value))
    			return;
    			
    		if is_array(value)
    		{
    			for (var i = 0; i < array_length(value); i++)
    				walk(value[i])
    		}
    		else if is_instanceof(value, gmlBlockNode)
    		{
    			var i = 0; repeat (array_length(value.statements))
    				walk(value.statements[i++])
    		}
    		else if is_struct(value) && !is_method(value)
    		{
    			value.inside = true;
    			
    			var names = struct_get_names(value);
    			var i = 0; repeat array_length(names)
    				walk(value[$ names[i++]])
    			
    			value.inside = false;
    		}
    	}
    	
    	var wlk_self = { visitor }, meth = method(wlk_self, walk);
    	wlk_self.walk = meth;
    	meth(self);
    }
    
}

function gmlLeafNode(d) : gmlNode() constructor
{
	self.data = d
	
	static _Compile = function  (compiler)
	{
		compiler.asm.Emit(__gml_op_pushconst, [self.data])
	}
}

function gmlBlockNode(statements) : gmlNode() constructor
{
	self.statements = statements
	
	static Fold = function ()
	{
		var i = 0;
		repeat array_length(self.statements)
		{
			self.statements[i] = self.statements[i].Fold();
			i++
		}
			
		return self;
	}
    
    static _Compile = function  (compiler)
	{
		for (var i = 0; i < array_length(self.statements); i++)
		{
			self.statements[i].Compile(compiler);
		}
	}
}

function gmlOpNode(op, lhs = undefined, rhs = undefined) : gmlNode() constructor
{
	self.op = op
	self.lhs = lhs
	self.rhs = rhs
	static Fold = function ()
	{
		self.lhs = self.lhs.Fold();
		self.rhs = self.rhs.Fold();
		
		// attempt to fold
		if is_instanceof(self.lhs, gmlLeafNode) && is_instanceof(self.rhs, gmlLeafNode)
		{
			var final = 0;

    		switch (self.op)
		    {
		    case token_type.plus: final = lhs.data + rhs.data; break;
		    case token_type.minus: final = lhs.data - rhs.data; break;
		    case token_type.divide: final = lhs.data / rhs.data; break;
		    case token_type.multiply: final = lhs.data * rhs.data; break;
		    case token_type.modulo: final = lhs.data % rhs.data; break;
		    case token_type.nullcoalesce: final = lhs.data ?? rhs.data; break;
		    case token_type.lessthan: final = lhs.data < rhs.data; break;
		    case token_type.biggerthan: final = lhs.data > rhs.data; break;
		    case token_type.b_and: final = lhs.data && rhs.data; break;
		    case token_type.b_or: final = lhs.data || rhs.data; break;
		    case token_type.b_equal: final = lhs.data == rhs.data; break;
		    case token_type.b_lesseq: final = lhs.data <= rhs.data; break;
		    case token_type.b_biggereq: final = lhs.data >= rhs.data; break;
		    case token_type.b_nequal: final = lhs.data != rhs.data; break;
		    case token_type.v_or: final = lhs.data | rhs.data; break;
		    case token_type.v_and: final = lhs.data & rhs.data; break;
		    case token_type.v_xor: final = lhs.data ^ rhs.data; break;
		    case token_type.bit_lshift: final = lhs.data << rhs.data; break;
		    case token_type.bit_rshift: final = lhs.data >> rhs.data; break;
		    case token_type.equal: final = lhs.data == rhs.data; break; // stinky legacy
		    }
		    
		    return new gmlLeafNode(final)
		}
		return self;
	}
	
	static _CompileShortcircuit = function (compiler, _branch_mnemonic, _deduced_value)
	{
		var expr_Bside = compiler.asm.CreateBlock() // lol
		var shortcircuit_block = compiler.asm.CreateBlock()
		var expr_tail = compiler.asm.CreateBlock()
		
		self.lhs.Compile(compiler); // lhs goes first since we're now only affected by EXECUTION order
		// there's no more popping a & b
		compiler.asm.ConnectBlock(_branch_mnemonic, [shortcircuit_block, expr_Bside])
		
		// expr b side
		compiler.asm.SelectBlock(expr_Bside)
		self.rhs.Compile(compiler);
		compiler.asm.ConnectBlock(__gml_op_jump, [expr_tail])
		
		// shortcircuit block
		compiler.asm.SelectBlock(shortcircuit_block)
		compiler.asm.Emit(__gml_op_pushconst, [_deduced_value])
		compiler.asm.ConnectBlock(__gml_op_jump, [expr_tail])
		
		// expr tail
		compiler.asm.SelectBlock(expr_tail)
	}
	static _Compile = function  (compiler)
	{
		var _kind;
		switch (self.op)
	    {
	    case token_type.plus: _kind = __gml_op_add; break;
	    case token_type.minus: _kind = __gml_op_subtract; break;
	    case token_type.divide: _kind = __gml_op_divide; break;
	    case token_type.multiply: _kind = __gml_op_multiply; break;
	    case token_type.modulo: _kind = __gml_op_modulus; break;
	    case token_type.nullcoalesce: _kind = __gml_op_nullish;  break;
	    case token_type.lessthan: _kind = __gml_op_bool_lt; break;
	    case token_type.biggerthan: _kind = __gml_op_bool_bt; break;
	    case token_type.b_and: _kind = __gml_op_bool_and;  break;
	    case token_type.b_or: _kind = __gml_op_bool_or;  break;
	    case token_type.b_equal: _kind = __gml_op_bool_equal;  break;
	    case token_type.b_lesseq: _kind = __gml_op_bool_lt_eq;  break;
	    case token_type.b_biggereq: _kind = __gml_op_bool_bt_eq;  break;
	    case token_type.b_nequal: _kind = __gml_op_bool_nequal;  break;
	    case token_type.v_or: _kind = __gml_op_bit_or; break;
	    case token_type.v_and: _kind = __gml_op_bit_and; break;
	    case token_type.v_xor: _kind = __gml_op_bit_xor; break;
	    case token_type.bit_lshift: _kind = __gml_op_bit_leftshift;  break;
	    case token_type.bit_rshift: _kind = __gml_op_bit_rightshift;  break;
	    case token_type.equal: _kind = __gml_op_bool_equal;  break; // stinky legacy
	    default: throw "Can't compile unknown token operation type!";
	    }
	    
	    if _kind == __gml_op_bool_or
	    {
	    	self._CompileShortcircuit(compiler, __gml_op_branch_true, true)
	    	return;
	    }
	    else if _kind == __gml_op_bool_and
	    {
	    	self._CompileShortcircuit(compiler, __gml_op_branch_false, false)
	    	return;
	    }
	    
		self.rhs.Compile(compiler);
		self.lhs.Compile(compiler);
		
	    compiler.asm.Emit(_kind);
	}
}
function gmlArrayNode(children) : gmlNode() constructor
{
	self.children = children
	
	static Fold = function ()
	{
		for (var i = 0; i < array_length(self.children); i++)
			self.children[i] = self.children[i].Fold()
			
		return self;
	}
	
	static _Compile = function  (compiler)
	{
		var _len = array_length(self.children);
		for (var i = _len - 1; i >= 0; i--)
			self.children[i].Compile(compiler);
			
		compiler.asm.Emit(__gml_op_build_array, [_len])
	}
}
function gmlStructNode(struct) : gmlNode() constructor 
{
    self.data = struct
    
    static Fold = function()
    {
    	struct_map(self.data, function (el)
    	{
    		return el.Fold();
    	})
    	
    	return self;
    }
    
    static _Compile = function  (compiler)
    {
    	compiler.asm.Emit(__gml_op_pushenv_emptystruct)
    	
    	var _len = struct_names_count(self.data);
    	var keys = struct_get_names(self.data);
    	for (var i = 0; i < _len; i++)
    	{
    		var key = keys[i], value = self.data[$ key]
    		
    		value.Compile(compiler);
    		compiler.asm.Emit(__gml_op_setvar, [key])
    	}
    	
    	compiler.asm.Emit(__gml_op_popenv_stack)
    }
}
function gmlVarNode(name) : gmlNode() constructor
{
	self.name = name;
	
	static Fold = function ()
	{
		if struct_exists(__gml.vm_constants, self.name)
			return new gmlLeafNode(__gml.vm_constants[$ self.name]);
		
		return self;
	}
	
	static _Compile = function  (compiler, is_lvalue)
	{
		is_lvalue ??= false;
		
		var _islocal = compiler.asm.IsLocal(self.name)
		var _set = __gml_op_setvar;
		var _get = __gml_op_pushvar;
		var _value = self.name;
		
		var _asset = __gml_get_builtin(self.name)
		
		if _asset != -1
		{
			_get = __gml_op_pushconst
			_value = _asset;
			if (is_lvalue)
				throw "Cannot assign to an asset.";
		}
		else if (_islocal)
		{
			if compiler.asm.IsStatic(self.name)
			{
				// static variable
				_set = __gml_op_setstatic;
				_get = __gml_op_pushstatic;
			}
			else
			{
				// normal local
				_set = __gml_op_setlocal;
				_get = __gml_op_pushlocal;
			}
		}
		
		compiler.asm.Emit(is_lvalue ? _set : _get, [_value])
	}
}
function gmlBuiltinVarInfo(_compile_get, _compile_set, _array_compile_get = undefined, _array_compile_set = undefined) constructor
{
	// callbacks take in a compiler like usual
	self.compile_get = _compile_get
	self.compile_set = _compile_set
	self.array_compile_get = _array_compile_get
	self.array_compile_set = _array_compile_set
	static CanArray = function ()
	{
		return !is_undefined(self.array_compile_get) || !is_undefined(self.array_compile_set)
	}
	static Error = function (_is_array, _is_set)
	{
		var verb = _is_set ? "set" : "get";
		var name = _is_array ? "array" : "variable";
		throw $"Cannot {verb} this builtin {name}."
	}
}
function __gml_builtinvar_info()
{
	static _single_compile = function (mnemonic, params = [])
	{
		return __gml_method_real({ mnemonic, params }, function (compiler)
		{
			compiler.asm.Emit(mnemonic, params);
		})
	}
	static _info = {
		"self": new gmlBuiltinVarInfo(_single_compile(__gml_op_pushself), undefined),
		"other": new gmlBuiltinVarInfo(_single_compile(__gml_op_pushother), undefined),
		"global": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_globalenv), undefined),
		"argument_count": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_argcount), undefined),
		"argument": new gmlBuiltinVarInfo(_single_compile(__gml_op_pushundefined), undefined, _single_compile(__gml_op_pushargument), _single_compile(__gml_op_setargument)),
#region generated builtin info
		"font_texture_page_size": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_font_texture_page_size), _single_compile(__gml_op_set_font_texture_page_size), undefined, undefined),
		"instance_count": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_instance_count), undefined, undefined, undefined),
		"instance_id": new gmlBuiltinVarInfo(undefined, undefined, _single_compile(__gml_op_push_instance_id), undefined),
		"alarm": new gmlBuiltinVarInfo(undefined, undefined, _single_compile(__gml_op_push_alarm), _single_compile(__gml_op_set_alarm)),
		"depth": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_depth), _single_compile(__gml_op_set_depth), undefined, undefined),
		"direction": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_direction), _single_compile(__gml_op_set_direction), undefined, undefined),
		"friction": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_friction), _single_compile(__gml_op_set_friction), undefined, undefined),
		"gravity": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_gravity), _single_compile(__gml_op_set_gravity), undefined, undefined),
		"gravity_direction": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_gravity_direction), _single_compile(__gml_op_set_gravity_direction), undefined, undefined),
		"id": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_id), undefined, undefined, undefined),
		"layer": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_layer), _single_compile(__gml_op_set_layer), undefined, undefined),
		"on_ui_layer": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_on_ui_layer), undefined, undefined, undefined),
		"solid": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_solid), _single_compile(__gml_op_set_solid), undefined, undefined),
		"speed": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_speed), _single_compile(__gml_op_set_speed), undefined, undefined),
		"managed": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_managed), undefined, undefined, undefined),
		"xprevious": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_xprevious), _single_compile(__gml_op_set_xprevious), undefined, undefined),
		"xstart": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_xstart), _single_compile(__gml_op_set_xstart), undefined, undefined),
		"yprevious": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_yprevious), _single_compile(__gml_op_set_yprevious), undefined, undefined),
		"ystart": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_ystart), _single_compile(__gml_op_set_ystart), undefined, undefined),
		"object_index": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_object_index), undefined, undefined, undefined),
		"event_number": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_event_number), undefined, undefined, undefined),
		"event_object": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_event_object), undefined, undefined, undefined),
		"event_type": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_event_type), undefined, undefined, undefined),
		"path_endaction": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_path_endaction), _single_compile(__gml_op_set_path_endaction), undefined, undefined),
		"path_index": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_path_index), undefined, undefined, undefined),
		"path_orientation": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_path_orientation), _single_compile(__gml_op_set_path_orientation), undefined, undefined),
		"path_position": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_path_position), _single_compile(__gml_op_set_path_position), undefined, undefined),
		"path_positionprevious": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_path_positionprevious), _single_compile(__gml_op_set_path_positionprevious), undefined, undefined),
		"path_scale": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_path_scale), _single_compile(__gml_op_set_path_scale), undefined, undefined),
		"path_speed": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_path_speed), _single_compile(__gml_op_set_path_speed), undefined, undefined),
		"room": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_room), _single_compile(__gml_op_set_room), undefined, undefined),
		"room_first": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_room_first), undefined, undefined, undefined),
		"room_height": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_room_height), _single_compile(__gml_op_set_room_height), undefined, undefined),
		"room_last": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_room_last), undefined, undefined, undefined),
		"room_persistent": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_room_persistent), _single_compile(__gml_op_set_room_persistent), undefined, undefined),
		"room_width": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_room_width), _single_compile(__gml_op_set_room_width), undefined, undefined),
		"in_sequence": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_in_sequence), _single_compile(__gml_op_set_in_sequence), undefined, undefined),
		"sequence_instance": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_sequence_instance), undefined, undefined, undefined),
		"drawn_by_sequence": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_drawn_by_sequence), _single_compile(__gml_op_set_drawn_by_sequence), undefined, undefined),
		"bbox_bottom": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_bbox_bottom), undefined, undefined, undefined),
		"bbox_left": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_bbox_left), undefined, undefined, undefined),
		"bbox_right": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_bbox_right), undefined, undefined, undefined),
		"bbox_top": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_bbox_top), undefined, undefined, undefined),
		"image_alpha": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_image_alpha), _single_compile(__gml_op_set_image_alpha), undefined, undefined),
		"image_angle": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_image_angle), _single_compile(__gml_op_set_image_angle), undefined, undefined),
		"image_blend": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_image_blend), _single_compile(__gml_op_set_image_blend), undefined, undefined),
		"image_index": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_image_index), _single_compile(__gml_op_set_image_index), undefined, undefined),
		"image_number": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_image_number), undefined, undefined, undefined),
		"image_speed": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_image_speed), _single_compile(__gml_op_set_image_speed), undefined, undefined),
		"image_xscale": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_image_xscale), _single_compile(__gml_op_set_image_xscale), undefined, undefined),
		"image_yscale": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_image_yscale), _single_compile(__gml_op_set_image_yscale), undefined, undefined),
		"mask_index": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_mask_index), _single_compile(__gml_op_set_mask_index), undefined, undefined),
		"sprite_height": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_sprite_height), undefined, undefined, undefined),
		"sprite_index": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_sprite_index), _single_compile(__gml_op_set_sprite_index), undefined, undefined),
		"sprite_width": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_sprite_width), undefined, undefined, undefined),
		"sprite_xoffset": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_sprite_xoffset), undefined, undefined, undefined),
		"sprite_yoffset": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_sprite_yoffset), undefined, undefined, undefined),
		"timeline_index": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_timeline_index), _single_compile(__gml_op_set_timeline_index), undefined, undefined),
		"timeline_loop": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_timeline_loop), _single_compile(__gml_op_set_timeline_loop), undefined, undefined),
		"timeline_position": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_timeline_position), _single_compile(__gml_op_set_timeline_position), undefined, undefined),
		"timeline_running": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_timeline_running), _single_compile(__gml_op_set_timeline_running), undefined, undefined),
		"timeline_speed": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_timeline_speed), _single_compile(__gml_op_set_timeline_speed), undefined, undefined),
		"view_camera": new gmlBuiltinVarInfo(undefined, undefined, _single_compile(__gml_op_push_view_camera), _single_compile(__gml_op_set_view_camera)),
		"view_current": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_view_current), undefined, undefined, undefined),
		"view_enabled": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_view_enabled), _single_compile(__gml_op_set_view_enabled), undefined, undefined),
		"view_hport": new gmlBuiltinVarInfo(undefined, undefined, _single_compile(__gml_op_push_view_hport), _single_compile(__gml_op_set_view_hport)),
		"view_surface_id": new gmlBuiltinVarInfo(undefined, undefined, _single_compile(__gml_op_push_view_surface_id), _single_compile(__gml_op_set_view_surface_id)),
		"view_visible": new gmlBuiltinVarInfo(undefined, undefined, _single_compile(__gml_op_push_view_visible), _single_compile(__gml_op_set_view_visible)),
		"view_wport": new gmlBuiltinVarInfo(undefined, undefined, _single_compile(__gml_op_push_view_wport), _single_compile(__gml_op_set_view_wport)),
		"view_xport": new gmlBuiltinVarInfo(undefined, undefined, _single_compile(__gml_op_push_view_xport), _single_compile(__gml_op_set_view_xport)),
		"view_yport": new gmlBuiltinVarInfo(undefined, undefined, _single_compile(__gml_op_push_view_yport), _single_compile(__gml_op_set_view_yport)),
		"debug_mode": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_debug_mode), undefined, undefined, undefined),
		"fps": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_fps), undefined, undefined, undefined),
		"fps_real": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_fps_real), undefined, undefined, undefined),
		"application_surface": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_application_surface), undefined, undefined, undefined),
		"program_directory": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_program_directory), undefined, undefined, undefined),
		"temp_directory": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_temp_directory), undefined, undefined, undefined),
		"cache_directory": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_cache_directory), undefined, undefined, undefined),
		"working_directory": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_working_directory), undefined, undefined, undefined),
		"event_data": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_event_data), undefined, undefined, undefined),
		"keyboard_key": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_keyboard_key), _single_compile(__gml_op_set_keyboard_key), undefined, undefined),
		"keyboard_lastchar": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_keyboard_lastchar), _single_compile(__gml_op_set_keyboard_lastchar), undefined, undefined),
		"keyboard_lastkey": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_keyboard_lastkey), _single_compile(__gml_op_set_keyboard_lastkey), undefined, undefined),
		"keyboard_string": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_keyboard_string), _single_compile(__gml_op_set_keyboard_string), undefined, undefined),
		"mouse_button": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_mouse_button), _single_compile(__gml_op_set_mouse_button), undefined, undefined),
		"mouse_lastbutton": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_mouse_lastbutton), _single_compile(__gml_op_set_mouse_lastbutton), undefined, undefined),
		"mouse_x": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_mouse_x), undefined, undefined, undefined),
		"mouse_y": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_mouse_y), undefined, undefined, undefined),
		"cursor_sprite": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_cursor_sprite), _single_compile(__gml_op_set_cursor_sprite), undefined, undefined),
		"game_display_name": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_game_display_name), undefined, undefined, undefined),
		"game_id": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_game_id), undefined, undefined, undefined),
		"game_project_name": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_game_project_name), undefined, undefined, undefined),
		"game_save_id": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_game_save_id), undefined, undefined, undefined),
		"current_day": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_current_day), undefined, undefined, undefined),
		"current_hour": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_current_hour), undefined, undefined, undefined),
		"current_minute": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_current_minute), undefined, undefined, undefined),
		"current_month": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_current_month), undefined, undefined, undefined),
		"current_second": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_current_second), undefined, undefined, undefined),
		"current_time": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_current_time), undefined, undefined, undefined),
		"current_weekday": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_current_weekday), undefined, undefined, undefined),
		"current_year": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_current_year), undefined, undefined, undefined),
		"delta_time": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_delta_time), undefined, undefined, undefined),
		"os_browser": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_os_browser), undefined, undefined, undefined),
		"os_device": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_os_device), undefined, undefined, undefined),
		"os_type": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_os_type), undefined, undefined, undefined),
		"os_version": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_os_version), undefined, undefined, undefined),
		"phy_active": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_active), _single_compile(__gml_op_set_phy_active), undefined, undefined),
		"phy_angular_damping": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_angular_damping), _single_compile(__gml_op_set_phy_angular_damping), undefined, undefined),
		"phy_angular_velocity": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_angular_velocity), _single_compile(__gml_op_set_phy_angular_velocity), undefined, undefined),
		"phy_bullet": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_bullet), _single_compile(__gml_op_set_phy_bullet), undefined, undefined),
		"phy_collision_points": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_collision_points), undefined, undefined, undefined),
		"phy_collision_x": new gmlBuiltinVarInfo(undefined, undefined, _single_compile(__gml_op_push_phy_collision_x), undefined),
		"phy_collision_y": new gmlBuiltinVarInfo(undefined, undefined, _single_compile(__gml_op_push_phy_collision_y), undefined),
		"phy_col_normal_x": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_col_normal_x), undefined, undefined, undefined),
		"phy_col_normal_y": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_col_normal_y), undefined, undefined, undefined),
		"phy_com_x": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_com_x), undefined, undefined, undefined),
		"phy_com_y": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_com_y), undefined, undefined, undefined),
		"phy_dynamic": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_dynamic), undefined, undefined, undefined),
		"phy_fixed_rotation": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_fixed_rotation), _single_compile(__gml_op_set_phy_fixed_rotation), undefined, undefined),
		"phy_inertia": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_inertia), undefined, undefined, undefined),
		"phy_kinematic": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_kinematic), undefined, undefined, undefined),
		"phy_linear_damping": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_linear_damping), _single_compile(__gml_op_set_phy_linear_damping), undefined, undefined),
		"phy_linear_velocity_x": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_linear_velocity_x), _single_compile(__gml_op_set_phy_linear_velocity_x), undefined, undefined),
		"phy_linear_velocity_y": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_linear_velocity_y), _single_compile(__gml_op_set_phy_linear_velocity_y), undefined, undefined),
		"phy_mass": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_mass), undefined, undefined, undefined),
		"phy_position_x": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_position_x), _single_compile(__gml_op_set_phy_position_x), undefined, undefined),
		"phy_position_xprevious": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_position_xprevious), undefined, undefined, undefined),
		"phy_position_y": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_position_y), _single_compile(__gml_op_set_phy_position_y), undefined, undefined),
		"phy_position_yprevious": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_position_yprevious), undefined, undefined, undefined),
		"phy_rotation": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_rotation), _single_compile(__gml_op_set_phy_rotation), undefined, undefined),
		"phy_sleeping": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_sleeping), undefined, undefined, undefined),
		"phy_speed": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_speed), undefined, undefined, undefined),
		"phy_speed_x": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_speed_x), _single_compile(__gml_op_set_phy_speed_x), undefined, undefined),
		"phy_speed_y": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_phy_speed_y), _single_compile(__gml_op_set_phy_speed_y), undefined, undefined),
		"browser_height": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_browser_height), undefined, undefined, undefined),
		"browser_width": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_browser_width), undefined, undefined, undefined),
		"webgl_enabled": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_webgl_enabled), undefined, undefined, undefined),
		"in_collision_tree": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_in_collision_tree), undefined, undefined, undefined),
		"room_speed": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_room_speed), _single_compile(__gml_op_set_room_speed), undefined, undefined),
		"score": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_score), _single_compile(__gml_op_set_score), undefined, undefined),
		"lives": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_lives), _single_compile(__gml_op_set_lives), undefined, undefined),
		"health": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_health), _single_compile(__gml_op_set_health), undefined, undefined),
		"event_action": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_event_action), undefined, undefined, undefined),
		"background_colour": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_background_colour), _single_compile(__gml_op_set_background_colour), undefined, undefined),
		"background_showcolour": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_background_showcolour), _single_compile(__gml_op_set_background_showcolour), undefined, undefined),
		"background_color": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_background_color), _single_compile(__gml_op_set_background_color), undefined, undefined),
		"background_showcolor": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_background_showcolor), _single_compile(__gml_op_set_background_showcolor), undefined, undefined),
		"display_aa": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_display_aa), undefined, undefined, undefined),
		"async_load": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_async_load), undefined, undefined, undefined),
		"iap_data": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_iap_data), undefined, undefined, undefined),
		"rollback_current_frame": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_rollback_current_frame), undefined, undefined, undefined),
		"rollback_confirmed_frame": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_rollback_confirmed_frame), undefined, undefined, undefined),
		"rollback_event_id": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_rollback_event_id), undefined, undefined, undefined),
		"rollback_event_param": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_rollback_event_param), undefined, undefined, undefined),
		"rollback_game_running": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_rollback_game_running), undefined, undefined, undefined),
		"rollback_api_server": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_rollback_api_server), undefined, undefined, undefined),
		"player_id": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_player_id), undefined, undefined, undefined),
		"player_local": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_player_local), undefined, undefined, undefined),
		"player_avatar_url": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_player_avatar_url), undefined, undefined, undefined),
		"player_avatar_sprite": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_player_avatar_sprite), undefined, undefined, undefined),
		"player_type": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_player_type), undefined, undefined, undefined),
		"player_user_id": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_player_user_id), undefined, undefined, undefined),
		"wallpaper_config": new gmlBuiltinVarInfo(_single_compile(__gml_op_push_wallpaper_config), undefined, undefined, undefined),
#endregion
	}
	
	return _info;
}
function gmlBuiltinVarNode(name) : gmlNode() constructor
{
	self.my_info = __gml_builtinvar_info()[$ name]
	if is_undefined(self.my_info)
		throw $"gmlBuiltinVarNode doesn't have any info associated to it for builtin: {name}"
	
	static _Compile = function  (compiler, is_lvalue)
	{
		var fn = is_lvalue ? self.my_info.compile_set : self.my_info.compile_get;
		if is_undefined(fn)
			self.my_info.Error(false, is_lvalue)
		fn(compiler);
	}
}
function gmlBuiltinVarIndexNode(info, index) : gmlNode() constructor
{
	// e.g. argument[...]
	// The reason we're doing it like this is because those kinds of things are not even arrays
	// semantically it makes sense to split them up from an access
	// hell, if you do:
	// var k = 1 ? argument : 0
	// k evaluates to undefined in actual GML
	if !info.CanArray()
		throw "Cannot use this builtin variable as an array!";
	self.my_info = info;
	self.index = index;
	
	static _Compile = function  (compiler, is_lvalue)
	{
		self.index.Compile(compiler);
		var fn = is_lvalue ? self.my_info.array_compile_set : self.my_info.array_compile_get;
		if is_undefined(fn)
			self.my_info.Error(false, is_lvalue)
		fn(compiler);
	}
}
function gmlAccessNode(node, index, how) : gmlNode() constructor 
{
    self.node = node;
    self.index = index;
    self.how = how;
    
    static Fold = function ()
    {
    	self.node = self.node.Fold();
    	
    	if !is_string(self.index)
    	{
	    	if !is_array(self.index)
	    		self.index = self.index.Fold();
	    	else
	    		self.index = array_map(self.index, function (el)
	    		{
	    			return el.Fold();
	    		})
    	}
    		
    	return self;
    }
    
    // I know for a FACT thats not the right english term
    // But english is my third language sooooo who cares
    static CompileIndexors = function (compiler)
    {
    	// they're calling it the best AST structure
    	// (im suffering the consequences)
    	if is_instanceof(self.index, gmlNode)
    		self.index.Compile(compiler);
    	else if is_array(self.index)
    	{
    		var _len = array_length(self.index);
    		for (var i = _len - 1; i >= 0; i--)
    			self.index[i].Compile(compiler);
    	}
    	else
    		compiler.asm.Emit(__gml_op_pushconst, [self.index])
    		
    	// push the element itself last
    	self.node.Compile(compiler);
    }
    
    static GetParameterCount = function ()
    {
    	// still suffering the consequences
    	if is_array(self.index)
    		return array_length(self.index);
		return 1;
    }
    
    static IsValidParameterCount = function (_paramcount)
    {
    	if self.how == token_type.hash
    		return _paramcount == 2; // must strictly be 2
    	
    	var _maximum = 1;
    	if is(self.how, token_type.at, token_type.open_bracket)
    		_maximum = 2;
    		
    	return _paramcount <= _maximum;
    }
    
    static CompileSingleEvaluation = function (compiler, perform)
    {
    	// COOL TRICK -- for an access node, we can duplicate the parameters required for the GET and SET of a compound operation!
    	// a[f()] += 1;
    	//   ^^^ so that this critter doesnt run twice, we duplicate the index and the array!
		
		// Compile the individual elements (Array + index)
		var _w = self.GetParameterCount();
		self.CompileIndexors(compiler);
		
		// I dont know why im writing this like we're gonna have more than 2 parameters for indexing
		// but hey, if you want, you can do so! just change GetParameterCount
		// This dups the individual elements so that we have enough for both the GET and SET
		switch (_w)
		{
		case 1: compiler.asm.Emit(__gml_op_dup2); break;
		case 2: compiler.asm.Emit(__gml_op_dup3); break;
		default: throw "Too many parameters to DUP on the stack for accessor!"
		}
		
		// Now the stack looks like: [ind, arr, ind, arr]
		// We need to actually evaluate it, so we compile the part which consumes the first copy, and pushes a value
		self.CompileOperation(compiler, false, false);
		
		// Now we have this little thingy: [ind, arr, lhs]
		perform(compiler, _w); // Perform the actual operation
		
		// Now stack is [ind, arr, final_value]
		// final value has to be thrown all the way back so that the SET can actually reach into the elements
		switch (_w)
		{
		case 1: compiler.asm.Emit(__gml_op_bury2); break;
		case 2: compiler.asm.Emit(__gml_op_bury3); break;
		default: throw "Too many parameters to BURY on the stack for accessor!" // not really needed but its consistent
		}
		// now [final_value, ind, arr]
		self.CompileOperation(compiler, true); // pass in is_lvalue to set, which consumes arr, then ind, and finally final_value
		// phew
		// that was physically exhausting to implement
    }
    
    static CompileOperation = function (compiler, is_lvalue, dotaccess_linger)
    {
    	is_lvalue ??= false;
    	
    	var _stack_paramcount = self.GetParameterCount();
    	if !self.IsValidParameterCount(_stack_paramcount)
    		throw $"Invalid amount of parameters supplied to accessor: {_stack_paramcount}";
    	
    	switch (self.how)
    	{
    	case token_type.dot:
    	case token_type.dollar:
    		// both instance accesses
    		compiler.asm.Emit(__gml_op_pushenv)
    		compiler.asm.Emit(is_lvalue ? __gml_op_setvar_stack : __gml_op_pushvar_stack)
    		if (!dotaccess_linger)
    			compiler.asm.Emit(__gml_op_popenv)
    		else
    			return true;
    		break;
    	
    	case token_type.qmark: 
    		compiler.asm.Emit(is_lvalue ? __gml_op_setmap : __gml_op_getmap);
    		break;
    	case token_type.v_or: 
    		compiler.asm.Emit(is_lvalue ? __gml_op_setlist : __gml_op_getlist);
    		break;
    	case token_type.hash: 
    		compiler.asm.Emit(is_lvalue ? __gml_op_setgrid : __gml_op_getgrid);
    		break;
    	case token_type.open_bracket: 
    	case token_type.at: 
    		if !is_lvalue
	    		repeat _stack_paramcount
	    			compiler.asm.Emit(__gml_op_getarray);
	    	else
	    	{
	    		// fetch until right before the tail
	    		repeat _stack_paramcount - 1
	    			compiler.asm.Emit(__gml_op_getarray);
    			compiler.asm.Emit(__gml_op_setarray);
	    	}
    		break; // who doesnt use COW disabled in the year of the lord 2026?
    	default: throw "Unimplemented accessor method in compiler."
    	}
    }
    
    static _Compile = function  (compiler, is_lvalue, dotaccess_linger = false)
    {
    	self.CompileIndexors(compiler)
    	return self.CompileOperation(compiler, is_lvalue, dotaccess_linger)
    }
}
function gmlFunctionNode(name, arg_names, block, is_constructor, inherit_call = undefined, arg_optionals = {}) : gmlNode() constructor
{
    self.name = name;
	self.arg_names = arg_names
    self.arg_optionals = arg_optionals
	self.block = block
    self.is_constructor = is_constructor
    self.inherit_call = inherit_call
    
    static Decouple = function ()
    {
    	self.name = ""
    	return self;
    }
    
    static HasName = function ()
    {
        return string_length(self.name) > 0
    }
    
    static Fold = function ()
    {
    	struct_map(self.arg_optionals, function (el)
    	{
    		return el.Fold();
    	})
    	
    	self.block = self.block.Fold();
    	
    	if self.is_constructor && !is_undefined(self.inherit_call)
    		self.inherit_call = self.inherit_call.Fold()
    	return self;
    }
    
    static _Compile = function  (compiler)
    {
        // the actual function body goes inside of another script
        // as to emulate how GM does it...
        var fn_name = self.HasName() ? self.name : $"__anon_{irandom(0xFFFFFF)}";
        var fn_script = compiler.CreateScript(fn_name);
        var main_script = compiler.SelectScript(fn_script);
        
        // we're now in the function's script, so..
        // register the locals as local variables so that the compiler outputs it correctly
        // NOTE: ARGUMENTS MUST BE ONE OF THE FIRST THINGS PUSHED AS LOCALS!! SO THAT THEY RESERVE THE
        // BEGINNING IDS!!!
        var arg_ids = []
        for (var i = 0; i < array_length(self.arg_names); i++)
        {
        	var _argname = self.arg_names[i]
        	array_push(arg_ids, compiler.asm.PushLocal(_argname))
        }
        
        // prelude it first with arg optionals, which are gonna be done like: arg ??= default_value;
        var _optionals = struct_get_names(self.arg_optionals);
        for (var i = 0; i < array_length(_optionals); i++)
        {
        	var _arg_name = _optionals[i], _optional = self.arg_optionals[$ _arg_name]
        	_optional.Compile(compiler); // rhs
        	compiler.asm.Emit(__gml_op_setlocal_nullish, [_arg_name]) // optimized combined instruction
        }
        
        if is_constructor
        {
        	if !is_undefined(self.inherit_call)
        	{
	        	// then, if we are inheriting something, call the inherited constructor's scope
	        	// compile it to push an "inheritance first argument" as to perform the right setups
	        	self.inherit_call.Compile(compiler, true);
	        	compiler.asm.Emit(__gml_op_pop)
        	}
        	compiler.asm.Emit(__gml_op_attach_statics)
        }
        
        self.block.Compile(compiler); // shove it all in baby
        compiler.SelectScript(main_script) // go back
        
        // now that we've set up the function's script, we can simply push a real function to the stack
        // for SOME GOD DAMN REASON, inside of static declarations ONLY, functions are returned as UNBOUND
        // because YYG cannot properly design a language
        var _mnemonic = compiler.asm.inside_of_static_declaration ? __gml_op_pushscript : __gml_op_pushmethod;
        compiler.asm.Emit(_mnemonic, [fn_script])
        
        // and actually register the script
        compiler.programdata.SetMetadata(fn_name, arg_ids, self.is_constructor)
    }
}

function gmlCallNode(node, params) : gmlNode() constructor
{
	self.node = node
	self.params = params
	self.is_new = false;
	
	static Fold = function ()
	{
		self.node = self.node.Fold();
		for (var i = 0; i < array_length(self.params); i++)
			self.params[i] = self.params[i].Fold();
		
		// try to possibly resolve calls on compile

		return self;
	}
	
	static _Compile = function  (compiler, _inheritance_mode = false)
	{
		var _len = array_length(self.params);
		
		// so that scoping quirks can work
		for (var i = _len - 1; i >= 0; i--)
			self.params[i].Compile(compiler);
		
		var mnemonic = self.is_new ? __gml_op_callnew : __gml_op_call;
		var response = self.node.Compile(compiler, false, !self.is_new); // not lvalue, but we want the dotaccess to not popenv
		
		// I want to explicitly check if its true, not if its truthy, so we do == true
		// so dont bully me
		if (response == true)
		{
			if (self.is_new)
				throw "Called node has incorrectly intercepted the request."
			// basically, this is used when we're evaluating something that needs the accessed environment to linger
			// on the stack for longer, such as:
			// constructor.StaticMethod()
			// popenv must happen AFTER the call
			mnemonic = __gml_op_callmethod;
		}
		
		compiler.asm.Emit(mnemonic, [_len, _inheritance_mode])
	}
}
function gmlNegateNode(node) : gmlNode() constructor
{
    self.node = node;
    
    static Fold = function ()
    {
    	self.node = self.node.Fold();
    	
    	if is_instanceof(self.node, gmlLeafNode)
    		return new gmlLeafNode(!self.node.data)
    	
    	return self;
    }
    
    static _Compile = function (compiler)
	{
		self.node.Compile(compiler);
		compiler.asm.Emit(__gml_op_negate)
	}
}
function gmlBitNegateNode(node) : gmlNode() constructor
{
    self.node = node;
    
    static Fold = function ()
    {
    	self.node = self.node.Fold();
    	
    	if is_instanceof(self.node, gmlLeafNode)
    		return new gmlLeafNode(~self.node.data)
    	
    	return self;
    }
    
    static _Compile = function  (compiler)
    {
    	self.node.Compile(compiler);
    	compiler.asm.Emit(__gml_op_bit_negate)
    }
}
function gmlDoUntilStatementNode(cond, block) : gmlNode() constructor 
{
    self.cond = cond;
    self.block = block;
    
    static Fold = function ()
    {
    	self.cond = self.cond.Fold();
    	self.block = self.block.Fold();
    	
    	if is_instanceof(self.cond, gmlLeafNode) && self.cond.data
    		return new gmlNode(); // kill useless do untils
    	
    	return self;
    }
    
    static _Compile = function  (compiler)
	{
	    var body_block = compiler.asm.CreateBlock();
	    var cond_block = compiler.asm.CreateBlock();
	    var exit_path  = compiler.asm.CreateBlock();
	
	    // straight into body block
	    compiler.asm.ConnectBlock(__gml_op_jump, [body_block]);
	
	    // body block
	    compiler.asm.BreakStackPush(exit_path);
	    compiler.asm.ContinueStackPush(cond_block);
	
	    compiler.asm.SelectBlock(body_block);
	    self.block.Compile(compiler);
	    compiler.asm.ConnectBlock(__gml_op_jump, [cond_block]);
	
	    compiler.asm.BreakStackPop();
	    compiler.asm.ContinueStackPop();
	
	    // use branch FALSE here!
	    compiler.asm.SelectBlock(cond_block);
	    self.cond.Compile(compiler);
	    compiler.asm.ConnectBlock(__gml_op_branch_false, [body_block, exit_path]);
	
	    // go away and cry
	    compiler.asm.SelectBlock(exit_path);
	}

}
function gmlIncrementNode(node, pre, val = 1) : gmlNode() constructor 
{
    self.node = node;
    self.pre = pre;
    self.val = val;
    
    static Fold = function ()
    {
    	self.node = self.node.Fold();
    	
    	return self;
    }
    
    static _Compile = function  (compiler)
	{
		if is_instanceof(self.node, gmlAccessNode)
		{
			// TRICK HERE TOO -- we can do the same
			var _performer = __gml_method_real(self, function (compiler, _w)
			{
				do_bury = function (compiler, _w)
				{
					// issue is, we now have a lingering stack value at the end, we need to bury it deep DEEP away:
					// stack looks like: [ind, arr, val, val]
					//   gotta bury this guy 3 or 4 deep ^^^ (for 2 params)
					switch (_w)
					{
					case 1: compiler.asm.Emit(__gml_op_bury3); break;
					case 2: compiler.asm.Emit(__gml_op_bury4); break;
					default: throw "Too many values to BURY inside of increment operation!"; // for consistency's sake...
					}
				}
				
				// we get [..., lhs]
				if (!self.pre)
				{
					compiler.asm.Emit(__gml_op_dup); // [..., lhs, lhs]
					do_bury(compiler, _w)
				}
				compiler.asm.Emit(__gml_op_addconst, [self.val]) // [..., lhs + 1] or [..., lhs, lhs + 1] if post
				if (self.pre)
				{
					compiler.asm.Emit(__gml_op_dup) // [..., lhs + 1, lhs + 1]
					do_bury(compiler, _w)
				}
				
				// now stack is [val, ind, arr, val]
				// phew
				// crisis averted..
			})
			self.node.CompileSingleEvaluation(compiler, _performer)
			return;
		}
		
	    self.node.Compile(compiler, false); // pushes old value
	    if (!self.pre)
	        compiler.asm.Emit(__gml_op_dup); // POST: keep old value
	    compiler.asm.Emit(__gml_op_addconst, [self.val]);
	    if (self.pre)
	        compiler.asm.Emit(__gml_op_dup); // PRE: keep new value
	    self.node.Compile(compiler, true); // pops new value and assigns
	}
}

function gmlVarStatementNode(name, value, type = token_type.k_var) : gmlNode() constructor 
{
    self.name = name;
    self.value = value;
    self.type = type;
    
    static IsHollowDeclaration = function ()
    {
    	return is_undefined(self.value);
    }
    
    static Fold = function ()
    {
    	if !self.IsHollowDeclaration()
    		self.value = self.value.Fold();
    	
    	return self;
    }
    
    static _CompileValue = function (compiler, _is_static)
    {
		compiler.asm.inside_of_static_declaration = _is_static;
    	if !self.IsHollowDeclaration()
    		self.value.Compile(compiler);
    	else
    		compiler.asm.Emit(__gml_op_pushundefined)
		compiler.asm.inside_of_static_declaration = false;
    }
    
    static _Compile = function  (compiler)
    {
    	var is_static = self.type == token_type.k_static
    	var is_global = self.type == token_type.k_globalvar
    	
    	if !is_global
    		compiler.asm.PushLocal(self.name, is_static);
    	else
    		compiler.AddGlobalName(self.name)
    	
    	if (is_static)
    	{
    		var exit_block = compiler.asm.CreateBlock();
    		var set_block = compiler.asm.CreateBlock();
    		
    		compiler.asm.Emit(__gml_op_pushstatic_is_set, [self.name])
    		compiler.asm.ConnectBlock(__gml_op_branch_false, [set_block, exit_block])
    		
    		// set block
    		compiler.asm.SelectBlock(set_block)
    		self._CompileValue(compiler, true)
    		compiler.asm.Emit(__gml_op_setstatic, [self.name])
    		compiler.asm.ConnectBlock(__gml_op_jump, [exit_block])
    		
    		// exit block
    		compiler.asm.SelectBlock(exit_block)
    	}
    	else
    	{
    		if is_global && self.IsHollowDeclaration()
    			return; // undefined globalvars dont compile to anything
    			
    		self._CompileValue(compiler, false)
    		compiler.asm.Emit(is_global ? __gml_op_setglobal : __gml_op_setlocal, [self.name])
    	}
    }
}

function gmlConditionalStatementNode(cond_expr, blk, type, elsebranch = undefined) : gmlNode() constructor
{
	self.cond_expr = cond_expr
	self.block = blk
	self.type = type
    self.elsebranch = elsebranch
    
    static Fold = function ()
    {
    	self.cond_expr = self.cond_expr.Fold();
    	self.block = self.block.Fold();
    	
    	if !is_undefined(self.elsebranch)
    		self.elsebranch = self.elsebranch.Fold();
        
    	if is_instanceof(self.cond_expr, gmlLeafNode) && !self.cond_expr.data
    		return is_undefined(self.elsebranch) ? new gmlNode() : self.elsebranch; // kill useless conditionals and replace with possible else branch if available
    		
    	return self;
    }
    
    static _CompileIf = function (compiler)
    {
    	var true_path = compiler.asm.CreateBlock();
    	var false_path = compiler.asm.CreateBlock();
    	var exit_path;
    	
    	if is_undefined(self.elsebranch)
    	{
    		// no else branch, false path IS the exit
    		exit_path = false_path;
    	}
    	else
    	{
    		// false is another detour, which ALSO connects to exit
    		exit_path = compiler.asm.CreateBlock();
    	}
    	
    	// main block
    	self.cond_expr.Compile(compiler);
    	compiler.asm.ConnectBlock(__gml_op_branch_true, [true_path, false_path]); // go to true/false
    	
    	// true block
    	compiler.asm.SelectBlock(true_path);
    	self.block.Compile(compiler);
    	compiler.asm.ConnectBlock(__gml_op_jump, [exit_path]);
    	
    	// false block (IF it is its own thing)
    	if !is_undefined(self.elsebranch)
    	{
    		compiler.asm.SelectBlock(false_path);
    		self.elsebranch.Compile(compiler);
    		compiler.asm.ConnectBlock(__gml_op_jump, [exit_path]);
    	}
    	
    	// .. and now continue in the exit block
    	compiler.asm.SelectBlock(exit_path);
    }
    
    static _CompileWhile = function (compiler)
    {
    	var cond_block = compiler.asm.CreateBlock();
    	var body_block = compiler.asm.CreateBlock();
    	var exit_path = compiler.asm.CreateBlock();
    	
    	// main block
    	compiler.asm.ConnectBlock(__gml_op_jump, [cond_block]);
    	
    	// cond jump
    	compiler.asm.SelectBlock(cond_block);
    	self.cond_expr.Compile(compiler);
    	compiler.asm.ConnectBlock(__gml_op_branch_true, [body_block, exit_path]);
    	
    	// body block
    	compiler.asm.BreakStackPush(exit_path);
    	compiler.asm.ContinueStackPush(cond_block);
    	
    	compiler.asm.SelectBlock(body_block);
    	self.block.Compile(compiler);
    	compiler.asm.ConnectBlock(__gml_op_jump, [cond_block]);
    	
    	compiler.asm.BreakStackPop();
    	compiler.asm.ContinueStackPop();
    	
    	// exit path
    	compiler.asm.SelectBlock(exit_path);
    }
    
    static _Compile = function  (compiler)
    {
    	// this node is both if and while..
    	if (self.type == token_type.k_while && !is_undefined(self.elsebranch))
    		throw "How does a while loop have an else ?"
    		
    	if (self.type == token_type.k_while)
    		self._CompileWhile(compiler)
    	else if (self.type == token_type.k_if)
    		self._CompileIf(compiler)
    	else
    		throw "Unsupported conditional"
    }
}

function gmlWithStatementNode(target, blk) : gmlNode() constructor
{
	self.target = target
	self.block = blk
	
	static Fold = function ()
	{
		self.target = self.target.Fold()
		self.block = self.block.Fold();
		
		return self;
	}
	
	static _Compile = function  (compiler)
	{
		var check_block = compiler.asm.CreateBlock();
		var body_block = compiler.asm.CreateBlock();
		var break_block = compiler.asm.CreateBlock();
		var exit_block = compiler.asm.CreateBlock();
		
		// setup the with
		self.target.Compile(compiler);
		compiler.asm.Emit(__gml_op_push_withiterator);
		compiler.asm.ConnectBlock(__gml_op_jump, [check_block]);
		
		// check block
		// during a normal un-broken cycle, withiterator handles the popping only
		// however, when break-ing mid loop, we dont reach it for it to do that
		// so we do it here
		compiler.asm.SelectBlock(break_block)
		compiler.asm.Emit(__gml_op_popenv);
		compiler.asm.ConnectBlock(__gml_op_jump, [exit_block]);
		
		// check block
		compiler.asm.SelectBlock(check_block)
		compiler.asm.Emit(__gml_op_push_withiterator_step); // this guy should pop off the previous env
		compiler.asm.ConnectBlock(__gml_op_branch_true, [body_block, exit_block]);
		
		// body block
		compiler.asm.SelectBlock(body_block)
		
		compiler.asm.BreakStackPush(break_block);
		compiler.asm.ContinueStackPush(check_block);
		
		self.block.Compile(compiler);
		
		compiler.asm.BreakStackPop();
		compiler.asm.ContinueStackPop();
		
		compiler.asm.ConnectBlock(__gml_op_jump, [check_block]);
		
		// exit block
		compiler.asm.SelectBlock(exit_block)
		compiler.asm.Emit(__gml_op_pop) // pop off the lingering iterator
	}
}

function gmlExprStatementNode(expr) : gmlNode() constructor
{
	self.expr = expr;
	
	if is_undefined(expr)
		throw $"Invalid expression with undefined value"
	
	static Fold = function ()
	{
		self.expr = self.expr.Fold();
		
		return self;
	}
	
	static _Compile = function  (compiler)
	{
		self.expr.Compile(compiler);
		compiler.asm.Emit(__gml_op_pop)
	}
}

function gmlLValueStatementNode(left, right, kind) : gmlNode() constructor
{
	self.left = left;
	self.right = right;
	self.kind = kind;
	
	static Fold = function ()
	{
		self.left = self.left.Fold();
		self.right = self.right.Fold();
		
		return self;
	}
	
	static _CompileOp = function (compiler)
	{
		var _kind;
		switch (self.kind)
		{
		case token_type.plus_equal: _kind = __gml_op_add; break;
		case token_type.minus_equal: _kind = __gml_op_subtract; break;
		case token_type.times_equal: _kind = __gml_op_multiply; break;
		case token_type.divide_equal: _kind = __gml_op_divide; break;
		case token_type.nullcoalesce_equal: _kind = __gml_op_nullish; break;
		case token_type.and_equal: _kind = __gml_op_bit_and; break;
		case token_type.or_equal: _kind = __gml_op_bit_or; break;
		case token_type.xor_equal: _kind = __gml_op_bit_xor; break;
		case token_type.modulo_equal: _kind = __gml_op_modulus; break;
		default: throw "Unsupported LValue statement operation in compiler.";
		}
		
		compiler.asm.Emit(_kind);
	}
	
	static _Compile = function  (compiler)
	{
		var _is_getset_op = self.kind != token_type.equal
		
		if _is_getset_op && is_instanceof(self.left, gmlAccessNode)
		{
			var _performer = __gml_method_real(self, function (compiler, _)
			{
				// we have done the GET. now we need to put in the rhs
				self.right.Compile(compiler)
				// stack is now [..., lhs, rhs], they must be reversed for the operation to work properly, we use swap
				compiler.asm.Emit(__gml_op_swap); // now [ind, arr, rhs, lhs]
				self._CompileOp(compiler); // now we can safely perform, stack becomes: [ind, arr, final_value]
			});
			self.left.CompileSingleEvaluation(compiler, _performer)
			return;
		}
		
		self.right.Compile(compiler)
		
		if _is_getset_op
		{
			// Generating code with is_lvalue as true basically sets it
			// so.. to do stuff like +=, we need to push the left VALUE, and perform the operation
			self.left.Compile(compiler, false);
			self._CompileOp(compiler);
		}
		
		self.left.Compile(compiler, true); // pass in is_lvalue too
	}
}

function gmlForStatementNode(parts, blk) : gmlNode() constructor
{
	if array_length(parts) != 3
		throw "Invalid gmlForStatementNode created"
		
	self.parts = parts
	self.block = blk
	
	static Fold = function ()
	{
		for (var i = 0; i < array_length(self.parts); i++)
		{
			var p = self.parts[i];
			
			if is_array(p)
				for (var j = 0; j < array_length(p); j++)
					p[j] = p[j].Fold();
			else
				self.parts[i] = p.Fold();
		}
			
		self.block = self.block.Fold();
		
		var cond = self.parts[1]
		if is_instanceof(cond, gmlLeafNode) && !cond.data
			return new gmlNode(); // expression is guaranteed to die
		
		return self;
	}
	
	static _CompilePart = function (idx, compiler)
	{
		// hey kenan I wanna beat you up
		// - kenan
		
		var p = self.parts[idx]
		
		if is_array(p)
			for (var i = 0; i < array_length(p); i++)
				p[i].Compile(compiler);
		else
			p.Compile(compiler);
	}
	
	static _Compile = function  (compiler)
	{
		var cond_block = compiler.asm.CreateBlock();
		var body_block = compiler.asm.CreateBlock();
		var step_block = compiler.asm.CreateBlock();
		var exit_path = compiler.asm.CreateBlock();
		
		// main block
		self._CompilePart(0, compiler);
		compiler.asm.ConnectBlock(__gml_op_jump, [cond_block])
		
		// cond block
		compiler.asm.SelectBlock(cond_block);
		self._CompilePart(1, compiler);
		compiler.asm.ConnectBlock(__gml_op_branch_true, [body_block, exit_path]);
		
		// body block
		compiler.asm.BreakStackPush(exit_path);
		compiler.asm.ContinueStackPush(step_block);
		
		compiler.asm.SelectBlock(body_block);
		self.block.Compile(compiler);
		compiler.asm.ConnectBlock(__gml_op_jump, [step_block]);
		
		compiler.asm.BreakStackPop();
		compiler.asm.ContinueStackPop();
		
		// step block
		compiler.asm.SelectBlock(step_block);
		self._CompilePart(2, compiler);
		compiler.asm.ConnectBlock(__gml_op_jump, [cond_block]);
		
		// exit path
		compiler.asm.SelectBlock(exit_path);
	}
}

function gmlRepeatStatementNode(times, blk) : gmlNode() constructor 
{
    self.times = times;
    self.block = blk;
    
    static Fold = function ()
    {
    	self.times = self.times.Fold();
    	self.block = self.block.Fold();
    	
    	if is_instanceof(self.times, gmlLeafNode) && self.times.data == 0
    		return new gmlNode();
    	
    	return self;
    }
    
    static _Compile = function  (compiler)
	{
	    var counter_name = $"__repeat_{compiler.temp_id++}";
	    compiler.asm.PushLocal(counter_name);
	
	    var cond_block = compiler.asm.CreateBlock();
	    var body_block = compiler.asm.CreateBlock();
	    var exit_path = compiler.asm.CreateBlock();
	
	    // entry block: evaluate repeat count once and store in hidden local
	    self.times.Compile(compiler);
	    compiler.asm.Emit(__gml_op_setlocal, [counter_name]);
	    compiler.asm.ConnectBlock(__gml_op_jump, [cond_block]);
	
	    // check counter > 0 then decrement
	    compiler.asm.SelectBlock(cond_block);
	    compiler.asm.Emit(__gml_op_pushconst, [0]);
	    compiler.asm.Emit(__gml_op_pushlocal, [counter_name]);
	    compiler.asm.Emit(__gml_op_bool_bt); // counter > 0
	    compiler.asm.ConnectBlock(__gml_op_branch_true, [body_block, exit_path]);
	
	    // run body, decrement counter, jump back to cond_block
	    compiler.asm.BreakStackPush(exit_path);
	    compiler.asm.ContinueStackPush(cond_block);
	
	    compiler.asm.SelectBlock(body_block);
	    self.block.Compile(compiler);
	
	    // decrement counter before looping back (also runs on continue if placed in a step_block)
	    compiler.asm.Emit(__gml_op_pushconst, [1]);
	    compiler.asm.Emit(__gml_op_pushlocal, [counter_name]);
	    compiler.asm.Emit(__gml_op_subtract);
	    compiler.asm.Emit(__gml_op_setlocal, [counter_name]);
	    compiler.asm.ConnectBlock(__gml_op_jump, [cond_block]);
	
	    compiler.asm.BreakStackPop();
	    compiler.asm.ContinueStackPop();
	
	    // exit path
	    compiler.asm.SelectBlock(exit_path);
	}
}

function gmlTryStatementNode(try_block, catch_block, catch_param_name = undefined, finally_block = undefined) : gmlNode() constructor
{
    self.try_block = try_block
    self.catch_block = catch_block
    self.catch_param_name = catch_param_name
    self.finally_block = finally_block
    
    static Fold = function ()
    {
    	self.try_block = self.try_block.Fold();
    	
    	if !is_undefined(self.catch_block)
    		self.catch_block = self.catch_block.Fold();
    		
    	return self;
    }
    
    static _Compile = function  (compiler)
	{
	    var try_block_id = compiler.asm.CreateBlock();
	    var catch_block_id = compiler.asm.CreateBlock();
	    var unhook_block_id = compiler.asm.CreateBlock();
	    var finally_block_id = compiler.asm.CreateBlock();
	    var exit_block_id = compiler.asm.CreateBlock();
	
	    // hook exception handler pointing to catch_block_id (or finally if no catch)
	    var handler_target = !is_undefined(self.catch_block) ? catch_block_id : finally_block_id;
	    compiler.asm.Emit(__gml_op_trycatch_push, [handler_target]);
	    compiler.asm.ConnectBlock(__gml_op_jump, [try_block_id]);
	
	    // try block
	    compiler.asm.SelectBlock(try_block_id);
	    compiler.asm.trycatch_depth++;
	    self.try_block.Compile(compiler);
	    compiler.asm.trycatch_depth--;
	    compiler.asm.ConnectBlock(__gml_op_jump, [unhook_block_id]);
	
	    // normal exit unhook -> jump to finally
	    compiler.asm.SelectBlock(unhook_block_id);
	    compiler.asm.Emit(__gml_op_trycatch_pop);
	    compiler.asm.ConnectBlock(__gml_op_jump, [finally_block_id]);
	
	    // catch block (ActivateTryCatch already popped the handler and pushed the err onto the stack)
	    compiler.asm.SelectBlock(catch_block_id);
	    if (!is_undefined(self.catch_block))
	    {
	        if (!is_undefined(self.catch_param_name))
	        {
	            compiler.asm.PushLocal(self.catch_param_name);
	            compiler.asm.Emit(__gml_op_setlocal, [self.catch_param_name]);
	        }
	        else
	        {
	            compiler.asm.Emit(__gml_op_pop); // discard unused exception value
	        }
	
	        self.catch_block.Compile(compiler);
	    }
	    compiler.asm.ConnectBlock(__gml_op_jump, [finally_block_id]);
	
	    // finally block -> exit
	    compiler.asm.SelectBlock(finally_block_id);
	    if (!is_undefined(self.finally_block))
	    {
	        self.finally_block.Compile(compiler);
	    }
	    compiler.asm.ConnectBlock(__gml_op_jump, [exit_block_id]);
	
	    // continue execution
	    compiler.asm.SelectBlock(exit_block_id);
	}

}

function gmlSwitchStatementNode(compared) : gmlNode() constructor 
{
    self.compared = compared
    self.cases = []
    
    static PushCase = function (value, stmts)
    {
        array_push(self.cases, { value, stmts })
    }
    
    static Fold = function ()
    {
    	self.compared = self.compared.Fold();
    	
    	array_foreach(self.cases, function (el)
    	{
    		if el.value != 0
    			el.value = el.value.Fold();
    		
    		for (var i = 0; i < array_length(el.stmts); i++)
    			el.stmts[i] = el.stmts[i].Fold();
    	})
    	
    	if array_length(self.cases) == 0
    		return new gmlNode(); // useless switch
    	
    	return self;
    }
    
    static _CompileStmts = function (compiler, stmts)
    {
    	for (var i = 0; i < array_length(stmts); i++)
			stmts[i].Compile(compiler);
    }
    
    static _Compile = function  (compiler)
	{
		var case_len = array_length(self.cases);
		var init_block = compiler.asm.CreateBlock();
		var exit_block = compiler.asm.CreateBlock();
		
		var case_bodies = [];
		var case_body_ends = [];
		var case_checks = [];
		var default_case_body = undefined;
		
		compiler.asm.ConnectBlock(__gml_op_jump, [init_block]);
		
		// init block
		compiler.asm.SelectBlock(init_block);
		self.compared.Compile(compiler);
		
		// Pass 1: build check blocks, body entry blocks, and capture body exit blocks
		for (var i = 0; i < case_len; i++)
		{
			var _casedata = self.cases[i];
			
			if (_casedata.value == 0)
			{
				// default case
				default_case_body = compiler.asm.CreateBlock();
				compiler.asm.SelectBlock(default_case_body);
				compiler.asm.BreakStackPush(exit_block);
	    		self._CompileStmts(compiler, _casedata.stmts);
	    		compiler.asm.BreakStackPop();
	    		
	    		// capture the actual last block emitted for this case
	    		array_push(case_body_ends, compiler.asm.current_block);
	    		
	    		// dummy passthru check to keep check/body indices aligned
	    		var dummy_passthru = compiler.asm.CreateBlock();
	    		
	    		array_push(case_bodies, default_case_body);
	    		array_push(case_checks, dummy_passthru);
	    		continue;
			}
			
			// normal case
			var _checkblock = compiler.asm.CreateBlock();
			var _bodyblock = compiler.asm.CreateBlock();
			
			// compile the check
			compiler.asm.SelectBlock(_checkblock);
			_casedata.value.Compile(compiler);
			compiler.asm.Emit(__gml_op_bool_softequal); // doesn't pop the original element
			
			// compile the body
			compiler.asm.SelectBlock(_bodyblock);
			compiler.asm.BreakStackPush(exit_block);
			self._CompileStmts(compiler, _casedata.stmts);
			compiler.asm.BreakStackPop();
			
			// capture the actual last block emitted for this case
			array_push(case_body_ends, compiler.asm.current_block);
			
			array_push(case_checks, _checkblock);
			array_push(case_bodies, _bodyblock);
		}
		
		// Pass 2: connect Check -> [Body, NextCheck] and BodyEnd -> NextBody
		for (var i = 0; i < case_len; i++)
		{
			var _body = case_bodies[i];
			var _body_end = case_body_ends[i];
			var _check = case_checks[i];
			var _is_last = i == (case_len - 1);
			
			var _next_body = _is_last ? exit_block : case_bodies[i + 1];
			var _next_check = _is_last ? exit_block : case_checks[i + 1];
			
			if (_is_last && !is_undefined(default_case_body))
				_next_check = default_case_body;
			
			if (_body == default_case_body)
			{
				// connect the END of default's body to _next_body (for fallthru or exit)
				_body_end.SetTerminator(__gml_op_jump, [_next_body]);
				
				// wire up dummy check passthru
				compiler.asm.SelectBlock(_check);
				compiler.asm.ConnectBlock(__gml_op_jump, [_next_check]);
				continue;
			}
			
			// connect check to body entry, or next check
			compiler.asm.SelectBlock(_check);
			compiler.asm.ConnectBlock(__gml_op_branch_true, [_body, _next_check]);
			
			// connect the END of this case's body to _next_body for fallthru
			_body_end.SetTerminator(__gml_op_jump, [_next_body]);
		}
		
		// connect init to the first check
		var _first_case = case_len == 0 ? exit_block : case_checks[0];
		compiler.asm.SelectBlock(init_block);
		compiler.asm.ConnectBlock(__gml_op_jump, [_first_case]);
		
		// fill up the exit block
		compiler.asm.SelectBlock(exit_block);
		compiler.asm.Emit(__gml_op_pop); // pop off the leftover value
	}

} 

function gmlTernaryNode(condition, truthy, falsy) : gmlNode() constructor 
{
    self.cond = condition
    self.truthy = truthy
    self.falsy = falsy;
    
    static Fold = function ()
    {
    	self.cond = self.cond.Fold();
    	self.truthy = self.truthy.Fold();
    	self.falsy = self.falsy.Fold();
    	
    	if is_instanceof(self.cond, gmlLeafNode)
    	{
    		// it is decidable right now!
    		return self.cond.data ? self.truthy : self.falsy;
    	}
    	
    	return self;
    }
    
    static _Compile = function  (compiler)
    {
    	var true_path = compiler.asm.CreateBlock();
    	var false_path = compiler.asm.CreateBlock();
    	var exit_path = compiler.asm.CreateBlock();
    	
    	self.cond.Compile(compiler);
    	compiler.asm.ConnectBlock(__gml_op_branch_true, [true_path, false_path]);
    	
    	// truey path
    	compiler.asm.SelectBlock(true_path);
    	self.truthy.Compile(compiler);
    	compiler.asm.ConnectBlock(__gml_op_jump, [exit_path])
    	
    	// truey path
    	compiler.asm.SelectBlock(false_path);
    	self.falsy.Compile(compiler);
    	compiler.asm.ConnectBlock(__gml_op_jump, [exit_path])
    	
    	// exit
    	compiler.asm.SelectBlock(exit_path);
    }
}

function gmlReturnStatementNode(node) : gmlNode() constructor 
{
    self.node = node;
    
    static Fold = function ()
    {
    	if !is_undefined(self.node)
    		self.node = self.node.Fold();
    	
    	return self;
    }
    
    static _Compile = function  (compiler)
    {
    	if !is_undefined(self.node)
    		self.node.Compile(compiler);
    	else
    		compiler.asm.Emit(__gml_op_pushundefined);
    		
    	compiler.asm.Emit(__gml_op_ret);
    }
}

function gmlInterruptStatementNode(type) : gmlNode() constructor 
{
    self.type = type
    
    static _Compile = function  (compiler)
    {
    	if !is(self.type, token_type.k_continue, token_type.k_break)
    		throw "Unsupported interrupt statement by compiler."
    	
    	var _target = (self.type == token_type.k_continue)
		    ? compiler.asm.ContinueStackPeek()
		    : compiler.asm.BreakStackPeek();
		
		repeat (compiler.asm.trycatch_depth - _target.trycatch_depth)
		    compiler.asm.Emit(__gml_op_trycatch_pop);
		
		compiler.asm.ConnectBlock(__gml_op_jump, [_target.block_id]);
    }
}
function gmlThrowStatementNode(message) : gmlNode() constructor 
{
    self.message = message;
    
    static _Compile = function  (compiler)
    {
    	self.message.Compile(compiler);
    	compiler.asm.Emit(__gml_op_throw);
    }
}
#endregion

__gml.last_tokenpos = undefined

#region parsing functions
function gml_consume(tokens)
{
    var tok = tokens.Consume();
    __gml.last_tokenpos = tok[2];
    return tok;
}

function gml_parse_match(tokens, tok, quiet = false)
{
	if !is_array(tok)
		tok = [tok]
	if !array_contains(tok, tokens.next_token[0])
	{
		if quiet
			return;
        
        for (var i = 0; i < array_length(tok); i++)
            tok[i] = gml_token_name(tok[i])
		throw $"Expected {tok} but got {gml_token_name(tokens.next_token[0])}"
	}
	
	return gml_consume(tokens);
}
function gml_parse_try_eat(tokens, tok)
{
    if !is_array(tok)
        tok = [tok]
    
    if gml_eof(tokens)
        return;
    
    if array_contains(tok, tokens.next_token[0])
    {
        gml_consume(tokens)
    }
}

function gml_parse_expr_leaf_node_primary(tokens)
{
	// number
	if tokens.next_token[0] == token_type.minus || tokens.next_token[0] == token_type.plus
	{
		var s = gml_consume(tokens)[0] == token_type.plus ? 1 : -1; // consume +/-
		var n = gml_parse_expr_leaf_node(tokens); // consume num and drop
		return new gmlOpNode(token_type.multiply, n, new gmlLeafNode(s))
	}
	if tokens.next_token[0] == token_type.number
	{
		var n = gml_consume(tokens)[1]; // consume num and drop
		return new gmlLeafNode(n);
	}
	
	// string
	if tokens.next_token[0] == token_type.text
	{
		var s = gml_consume(tokens)[1];
		return new gmlLeafNode(s);
	}
	
	// array
	if tokens.next_token[0] == token_type.open_bracket
	{
		var contents = []
		gml_consume(tokens); // consume [
		while tokens.next_token[0] != token_type.close_bracket
		{
			var s = gml_parse_expr_ops(tokens)
			if tokens.next_token[0] != token_type.comma && tokens.next_token[0] != token_type.close_bracket
				throw "Invalid array syntax (expected a comma or a closing bracket for array end)"
			else if tokens.next_token[0] != token_type.close_bracket
				gml_consume(tokens); // consume ,
				
			array_push(contents, s);
		}
		
		gml_consume(tokens); // consume ]
		return new gmlArrayNode(contents) 
	}
	
    // struct
    if tokens.next_token[0] == token_type.open_brace
    {
        var struct = {}
        gml_consume(tokens) // {
        
        while tokens.next_token[0] != token_type.close_brace
        {
            var key;
            
            // parse key
            if tokens.next_token[0] == token_type.symbol
                key = gml_parse_match(tokens, token_type.symbol)[1];
            else
                key = gml_parse_match(tokens, token_type.text)[1];
            
            var value;
            
            if tokens.next_token[0] == token_type.colon
            {
                gml_parse_match(tokens, token_type.colon) // :
                value = gml_parse_expr_ops(tokens)
            }
            else 
        		value = new gmlVarNode(key);
            
            if tokens.next_token[0] == token_type.comma
            {
                gml_parse_match(tokens, token_type.comma)
            }
            else if tokens.next_token[0] != token_type.close_brace 
            {
            	throw "Expected comma in kvp list"
            }
            
            struct[$ key] = value;
        }
        
        gml_parse_match(tokens, token_type.close_brace)
        
        return new gmlStructNode(struct)
    }
    
	// symbol
	if tokens.next_token[0] == token_type.symbol
	{
		var name = gml_parse_match(tokens, token_type.symbol)[1];
		var _isbuiltin = struct_exists(__gml_builtinvar_info(), name)
		return _isbuiltin ? new gmlBuiltinVarNode(name) : new gmlVarNode(name);
	}
	
	// functions
	if tokens.next_token[0] == token_type.func
	{
		gml_consume(tokens); // consume func
        
        var name = "";
        if tokens.next_token[0] == token_type.symbol
        {
            name = gml_consume(tokens)[1];
        }
        
		gml_parse_match(tokens, token_type.open_paren);
		
		var arg_names = []
		var arg_optionals = {}
        
		while tokens.next_token[0] != token_type.close_paren
		{
			var symb = gml_parse_match(tokens, token_type.symbol)[1]
			array_push(arg_names, symb)
            
            if tokens.next_token[0] == token_type.equal
            {
                gml_consume(tokens); // =
                var expr = gml_parse_expr_ops(tokens)
                arg_optionals[$ symb] = expr;
            }
			
			gml_parse_match(tokens, token_type.comma, true)
		}
		gml_parse_match(tokens, token_type.close_paren)
        
        // inheritance
        var inherit_call = undefined;
        
        if tokens.next_token[0] == token_type.colon
        {
            gml_consume(tokens);
            inherit_call = gml_parse_expr_leaf_node(tokens)
            
            if !is_instanceof(inherit_call, gmlCallNode)
                throw "Can't inherit this!"
                
            //inherit_call.is_new = true;
        }
		
        var is_construct = false;
        
        if tokens.next_token[0] == token_type.k_constructor
        {
            gml_consume(tokens); // constructor
            is_construct = true;
        }
        
        if !is_construct && !is_undefined(inherit_call)
            throw "Can't inherit on a non-constructor function"
        
		// keep track of what functions are visible and where
		var blk = gml_parse_block(tokens);
		
		var node = new gmlFunctionNode(name, arg_names, blk, is_construct, inherit_call, arg_optionals)
			
		return node;
	}
	
	// paren
	if tokens.next_token[0]	== token_type.open_paren
	{
		gml_consume(tokens)
		var s = gml_parse_expr_ops(tokens)
		if gml_consume(tokens)[0] != token_type.close_paren
			throw "Open parenthesis must be closed."
			
		return s;
	}
}

function gml_parse_expr_leaf_incr(tokens)
{
    if is(tokens.next_token[0], token_type.increment, token_type.decrement)
    {
        var value = gml_consume(tokens)[0] == token_type.decrement ? 2 : 4;
        return value;
    }
    
    return false;
}

#region parsing leaf stages

function gml_is_acessortoken(tok)
{
	switch (tok)
    {
    case token_type.qmark: // ?
    case token_type.v_or: // |
    case token_type.dollar: // $
    case token_type.at: // @
    case token_type.hash: // #
    	return true;
    }
    
    return false;
}

// stage 1 - parse member accesses like a.b[0][1].c
function gml_parse_expr_leaf_node_is_member(token)
{
	return is(token, token_type.dot, token_type.open_bracket)
}
function gml_parse_expr_leaf_node_member(primary, tokens)
{
    while gml_parse_expr_leaf_node_is_member(tokens.next_token[0])
    {
        var toktype = gml_consume(tokens)[0];
        var type = toktype;
        var index = 0;
        
        if (toktype == token_type.dot)
        {
            index = gml_parse_match(tokens, token_type.symbol)[1];
        }
        else if (toktype == token_type.open_bracket) 
        {
            // weird accessing things
            if gml_is_acessortoken(tokens.next_token[0])
                type = gml_consume(tokens)[0];
            
        	index = [gml_parse_expr_ops(tokens)];
            
            // 2d array accessing
            if (tokens.next_token[0] == token_type.comma)
            {
            	gml_parse_match(tokens, token_type.comma) // ,
                index[1] = gml_parse_expr_ops(tokens);
            }
            
            gml_parse_match(tokens, token_type.close_bracket) // ]
        }
        
        var original_primary = primary;
        primary = new gmlAccessNode(primary, index, type);
        
        // for builtin indexing syntax now..
        if (type == token_type.open_bracket && is_instanceof(original_primary, gmlBuiltinVarNode))
        {
        	// COULD be a builtin
        	var info = original_primary.my_info;
    		// is infact a builtin
    		if array_length(index) > 1
    			throw "Too many indices passed into builtin";
    		primary = new gmlBuiltinVarIndexNode(info, index[0]);
        }
    }
    
	return primary;
}

// stage 2 - parse calls like a.b()
function gml_parse_expr_leaf_node_call(mb_node, tokens)
{
	while tokens.next_token[0] == token_type.open_paren
	{
	    gml_consume(tokens); // (
		
		var pars = []
		while tokens.next_token[0] != token_type.close_paren && !gml_eof(tokens)
		{
			var s = gml_parse_expr_ops(tokens)
			array_push(pars, s);
			
			gml_parse_match(tokens, token_type.comma, true);
		}
		gml_parse_match(tokens, token_type.close_paren);
		
		mb_node = new gmlCallNode(mb_node, pars);
	}
	
	return mb_node;
}

// combined stage to continuously parse the stages 1 and 2
// handles stuff like a[1]()
function gml_parse_expr_leaf_node_postfixes(tokens, node = undefined)
{
	// enum handling happens first
    if tokens.next_token[0] == token_type.symbol
    {
        var enumname = tokens.next_token[1]
        if gml_has_enum(enumname)
        {
            gml_parse_match(tokens, token_type.symbol)
            gml_parse_match(tokens, token_type.dot)
            var enumval = gml_parse_match(tokens, token_type.symbol)[1]
            
            return new gmlLeafNode(gml_get_enum(enumname, enumval))
        }
    }
    
    // combined
	node ??= gml_parse_expr_leaf_node_primary(tokens)
	
	while (true)
	{
		var next_tok = tokens.next_token[0]
		
		if gml_parse_expr_leaf_node_is_member(next_tok)
			node = gml_parse_expr_leaf_node_member(node, tokens)
		else if next_tok == token_type.open_paren
			node = gml_parse_expr_leaf_node_call(node, tokens)
		else
			break;
	}
	
	return node;
}

// stage 3 - parse modifiers like new a.b[9]()
// this links back to the postfixes stage above to handle stuff like new a().b
function gml_parse_expr_leaf_node_modifiers(tokens)
{
	if tokens.next_token[0] == token_type.k_new
	{
		gml_consume(tokens); // new
		
		// handle the call ourselves now
		var primary = gml_parse_expr_leaf_node_primary(tokens)
		while gml_parse_expr_leaf_node_is_member(tokens.next_token[0])
			primary = gml_parse_expr_leaf_node_postfixes(tokens, primary) // only parse up to the desired levels
			
		var callnode = gml_parse_expr_leaf_node_call(primary, tokens)
		
		callnode.is_new = true;
		return gml_parse_expr_leaf_node_postfixes(tokens, callnode); // LINK BACK to earlier stages that loop
	}
	
	return gml_parse_expr_leaf_node_postfixes(tokens);
}

// stage 4 - parse unary like ++a or ~n
// no linking back, this is the last stage
function gml_parse_expr_leaf_node_unary(tokens)
{
	while tokens.next_token[0] == token_type.negate
	{
	    gml_consume(tokens) // !
	    var n = gml_parse_expr_leaf_node_unary(tokens)
	    return new gmlNegateNode(n);
	}
	
	while tokens.next_token[0] == token_type.v_negate
	{
	    gml_consume(tokens) // ~
	    var n = gml_parse_expr_leaf_node_unary(tokens)
	    return new gmlBitNegateNode(n);
	}
	
	var leafincr = gml_parse_expr_leaf_incr(tokens)
	if leafincr
	{
	    var n = gml_parse_expr_leaf_node_unary(tokens)
	    return new gmlIncrementNode(n, true, leafincr - 3)
	}

	var core = gml_parse_expr_leaf_node_modifiers(tokens)
	
	var leafincr = gml_parse_expr_leaf_incr(tokens)
	if leafincr
	{
	    core = new gmlIncrementNode(core, false, leafincr - 3)
	}
	
	return core;
}

function gml_parse_expr_leaf_node(tokens)
{
	return gml_parse_expr_leaf_node_unary(tokens);
}

#endregion

function gml_parse_expr_ops(tokens, odepth = undefined)
{
    // from least to most
	static depths = [
    undefined, 
    
    token_type.v_and, 
    token_type.v_or, 
    token_type.v_xor, 
    token_type.bit_lshift, 
    token_type.bit_rshift, 
    
    token_type.divide, 
    token_type.modulo, 
    token_type.multiply,
    token_type.minus, 
    token_type.plus,
    
    token_type.nullcoalesce,
    
    token_type.b_equal, 
    token_type.b_nequal, 
    token_type.b_biggereq, 
    token_type.b_lesseq, 
    token_type.biggerthan, 
    token_type.lessthan,
    
    token_type.b_and, 
    token_type.b_or, 
    
    token_type.qmark, 
    
    token_type.equal, // interpreted as ==
    /*token_type.plus_equal, 
    token_type.minus_equal, 
    token_type.times_equal, 
    token_type.divide_equal, */
    ]
    
    if is_undefined(odepth)
        odepth = array_length(depths) - 1
    
	var tmatch = depths[odepth]
	
	if tmatch == undefined
	{
		// parse leaf
		return gml_parse_expr_leaf_node(tokens)
	}
    
	var root = gml_parse_expr_ops(tokens, odepth - 1)
    
	if gml_eof(tokens) || tokens.next_token[0] == token_type.semicolon
		return root
    
    if is_undefined(root)
    {
        throw $"Invalid left hand side term"
    }
    
	while tokens.next_token[0] == tmatch
	{
		gml_consume(tokens) // consume op
        
        var rhs = gml_parse_expr_ops(tokens, odepth - 1);
        
        if tmatch == token_type.qmark
        {
            gml_parse_match(tokens, token_type.colon)
            
            var falsy = gml_parse_expr_ops(tokens, odepth - 1)
            
            root = new gmlTernaryNode(root, rhs, falsy);
        }
		else 
            root = new gmlOpNode(tmatch, root, rhs) 
		
		if gml_eof(tokens)
			return root
	}
	
	return root;
}

// code parser
function gml_parse_block(tokens, top = false)
{
	if !top
	{
		if tokens.next_token[0] != token_type.open_brace
		{
			// only parse 1 statement
			var s = gml_parse_statement(tokens);
	        gml_parse_try_eat(tokens, token_type.semicolon)
	        
	        return new gmlBlockNode(is_array(s) ? s : [s]);
		}
	    
	    gml_consume(tokens); // consume {
	}

	var stat = []
	
	while (!top && tokens.next_token[0] != token_type.close_brace) || (top && tokens.next_token[0] != token_type.eof)
	{
        var s = gml_parse_statement(tokens);
        
        if is_array(s)
        {
        	for (var i = 0; i < array_length(s); i++)
        	{
        		var st = s[i]
        		// hoist statics to the top
        		if is_instanceof(st, gmlVarStatementNode) && st.type == token_type.k_static
        		{
        			array_delete(s, i, 1)
        			i--; // realign
        			array_insert(stat, 0, st)
        		}
        	}
        }
    	array_extend(stat, s)
        	
        gml_parse_try_eat(tokens, token_type.semicolon)
	}
    
    if !top
		gml_parse_match(tokens, token_type.close_brace)
	
	return new gmlBlockNode(stat);
}

function gml_parse_statement(tokens)
{
    if tokens.next_token[0] == token_type.semicolon
    {
        return [];
    }
    
	var tok = tokens.next_token
	switch tok[0]
	{
	case token_type.k_if:
	case token_type.k_while:
		gml_consume(tokens)
		
		var e = gml_parse_expr_ops(tokens)
		
		gml_parse_try_eat(tokens, token_type.k_then)
		
		var blk = gml_parse_block(tokens)
        
        var elsepart = undefined
        
        if tokens.next_token[0] == token_type.k_else
        {
            if (tok[0] != token_type.k_if)
                throw "Else can only follow an if";
            
            gml_consume(tokens); // else
            elsepart = gml_parse_block(tokens)
        }
		
		return new gmlConditionalStatementNode(e, blk, tok[0], elsepart)
        
    case token_type.k_with:
        gml_consume(tokens);
        
        var target = gml_parse_expr_ops(tokens)
        var blk = gml_parse_block(tokens)
        
        return new gmlWithStatementNode(target, blk)
		
    case token_type.k_do:
        gml_consume(tokens)
        var blk = gml_parse_block(tokens)
        
        gml_parse_match(tokens, token_type.k_until)
        var cond = gml_parse_expr_ops(tokens)
        
        return new gmlDoUntilStatementNode(cond, blk)
        
	case token_type.k_for:
		gml_consume(tokens)
		
		gml_parse_match(tokens, token_type.open_paren)
		
		// parse all 3 expressions
		var parts = []
        
        parts[0] = gml_parse_statement(tokens)
        gml_parse_match(tokens, token_type.semicolon);
        
        // an undefined condition is simply true
        parts[1] = gml_parse_expr_ops(tokens);
        if (is_undefined(parts[1]))
        	parts[1] = new gmlLeafNode(1)
        gml_parse_match(tokens, token_type.semicolon);
        
        parts[2] = gml_parse_statement(tokens)
		
        gml_parse_match(tokens, token_type.close_paren)
        
		var blk = gml_parse_block(tokens)
		return new gmlForStatementNode(parts, blk)
        
    case token_type.k_throw:
        gml_consume(tokens)
        
        var message = gml_parse_expr_ops(tokens)
        
        return new gmlThrowStatementNode(message)
        
    case token_type.k_try:
        gml_consume(tokens)
        
        var tryblk = gml_parse_block(tokens);
        var catchblk = undefined, finallyblk = undefined;
        var catchparam = undefined
        
        if tokens.next_token[0] == token_type.k_catch
        {
            gml_consume(tokens) // catch
            
            if tokens.next_token[0] == token_type.open_paren
            {
                gml_consume(tokens) // (
                catchparam = gml_parse_match(tokens, token_type.symbol)[1]
                gml_parse_match(tokens, token_type.close_paren)
            }
            
            catchblk = gml_parse_block(tokens)
        }
        
        if tokens.next_token[0] == token_type.k_finally
        {
            gml_consume(tokens) // finally
            
            finallyblk = gml_parse_block(tokens)
        }
        
        return new gmlTryStatementNode(tryblk, catchblk, catchparam, finallyblk)
        
    case token_type.k_repeat:
        gml_consume(tokens)
        
        var times = gml_parse_expr_ops(tokens)
        var blk = gml_parse_block(tokens)
        
        return new gmlRepeatStatementNode(times, blk);
        
    case token_type.k_return:
        gml_consume(tokens);
        
        return new gmlReturnStatementNode(gml_parse_expr_ops(tokens))
        
    case token_type.k_exit:
        gml_consume(tokens);
        
        return new gmlReturnStatementNode(undefined)
        
    case token_type.k_break:
    case token_type.k_continue:
        return new gmlInterruptStatementNode(gml_consume(tokens)[0])
        
    case token_type.k_var:
    case token_type.k_static:
    case token_type.k_globalvar:
        gml_consume(tokens)
        
        var stmts = [];
        
        do
        {
            if array_length(stmts) > 0
                gml_parse_match(tokens, token_type.comma)
            
            var name = gml_parse_match(tokens, token_type.symbol)[1]; // name
            var value = undefined;
            
            if (tokens.next_token[0] == token_type.equal)
            {
                gml_parse_match(tokens, token_type.equal) // =
                value = gml_parse_expr_ops(tokens) // expr
            }
            
            var node = new gmlVarStatementNode(name, value, tok[0]);
            
            array_push(stmts, node);
        } until (tokens.next_token[0] != token_type.comma)
        
        return stmts;
        
    case token_type.k_enum:
        gml_consume(tokens);
        
        var wholename = gml_parse_match(tokens, token_type.symbol)[1];
        gml_parse_match(tokens, token_type.open_brace)
        
        var count = 0;
        
        while tokens.next_token[0] != token_type.close_brace
        {
            var valuename = gml_parse_match(tokens, token_type.symbol)[1];
            
            if tokens.next_token[0] == token_type.equal
            {
                gml_parse_match(tokens, token_type.equal);
                count = gml_parse_match(tokens, token_type.number)[1];
            }
            
            gml_add_enum(wholename, valuename, count++)
            
            if tokens.next_token[0] == token_type.comma
                gml_parse_match(tokens, token_type.comma); // ,
            else if tokens.next_token[0] != token_type.close_brace
            	throw $"Unexpected token in enum definition: {gml_token_name(tokens.next_token[0])}"
        }
        gml_parse_match(tokens, token_type.close_brace) // }
        return [];
        
    case token_type.k_switch:
        gml_consume(tokens)
        
        var compared = gml_parse_expr_ops(tokens)
        
        gml_parse_match(tokens, token_type.open_brace) // {
        
        var node = new gmlSwitchStatementNode(compared)
        
        while tokens.next_token[0] != token_type.close_brace
        {
            var case_value = 0
            
            if tokens.next_token[0] == token_type.k_default
            {
                gml_consume(tokens) // default
            }
            else 
            {
                gml_parse_match(tokens, token_type.k_case) // case
                case_value = gml_parse_expr_ops(tokens)
            }
            
            gml_parse_match(tokens, token_type.colon) // :
            
            var case_statements = []
            
            while !is(tokens.next_token[0], token_type.close_brace, token_type.k_case, token_type.k_default)
            {
                var stmt = gml_parse_statement(tokens)
                gml_parse_try_eat(tokens, token_type.semicolon)
                
                array_extend(case_statements, stmt)
            }
            node.PushCase(case_value, case_statements)
        }
        
        gml_parse_match(tokens, token_type.close_brace)
        return node;
		
    case token_type.k_delete:
        gml_consume(tokens) // delete
        var leaf = gml_parse_expr_leaf_node(tokens);
        return new gmlLValueStatementNode(leaf, new gmlLeafNode(undefined), token_type.equal);
        
	default:
		var possible_left = gml_parse_expr_leaf_node(tokens);
		if is_undefined(possible_left)
		{
			// no expression there, so no node
			return [];
		}
		
		var is_lvalue = is(tokens.next_token[0], token_type.plus_equal, token_type.equal, token_type.minus_equal, token_type.times_equal, token_type.divide_equal, token_type.nullcoalesce_equal, token_type.and_equal, token_type.or_equal, token_type.xor_equal, token_type.modulo_equal)
		
		if is_lvalue
		{
			var lvtok = gml_consume(tokens) // = or sth
			return new gmlLValueStatementNode(possible_left, gml_parse_expr_ops(tokens), lvtok[0]);
		}
		
		return new gmlExprStatementNode(possible_left);
	}
}

function gml_eof(tokens)
{
    return tokens.Depleted() || tokens.next_token[0] == token_type.eof;
}

#endregion

#region enum managing
function gml_add_enum(enum_name, name, value)
{
    if !struct_exists(__gml.gml_enums, enum_name)
        __gml.gml_enums[$ enum_name] = {}
    
    __gml.gml_enums[$ enum_name][$ name] = value;
}

function gml_has_enum(enum_name)
{
    return struct_exists(__gml.gml_enums, enum_name)
}

function gml_get_enum(enum_name, name)
{
    return __gml.gml_enums[$ enum_name][$ name]
}
#endregion

#region parser definitions & outsider stuff
function gmlError(error, pos) constructor
{
    self.error = error;
    self.pos = pos;
}

function gml_is_error(returned)
{
    return is_instanceof(returned, gmlError)
}

function gmlAST(top) constructor
{
    self.top = top

    static FromNewTop = function (newtop)
    {
        return new gmlAST(newtop)
    }
}
function gml_parse(code, macros = {})
{
    var consumer = new gmlStringConsumer(code);
    var tokens = new gmlTokenizer(consumer)

    if struct_names_count(macros) > 0
    {
        var macro_names = struct_get_names(macros);
        for (var i = 0; i < array_length(macro_names); i++)
        {
            var macro_name = macro_names[i], macro_str = macros[$ macro_name]
            tokens.AddMacro(macro_name, macro_str)
        }
    }

    tokens.Do();

    try
    {
        __gml.gml_enums = {}
        var AST = gml_parse_block(tokens, true).Fold()
    }
    catch (error)
    {
        var last_pos = tokens.next_token[2]
        trace($"gml_parse: compile error at line {last_pos.line} column {last_pos.column}: {error}")
        return new gmlError(error, last_pos);
    }
    finally
    {
        tokens.Dispose();
    }

    return new gmlAST(AST);
}
#endregion

#region compiler
function __gml_print_instructions(instructions)
{
	for (var j = 0; j < array_length(instructions); j++)
    {
        var inst = instructions[j];
        var op_str = script_get_name(inst[0]);

        // format any operands after index 0
        var args_str = "";
        for (var k = 1; k < array_length(inst); k++)
        {
            args_str += (k > 1 ? ", " : " ") + string(inst[k]);
        }

        trace($"    [{j}] {op_str}{args_str}");
    }
}

function gml_compiler_build_instruction(mnemonic, parameters)
{
	var i = [mnemonic]
    array_copy(i, 1, parameters, 0, array_length(parameters))
    return i;
}

function gmlFlowBlock() constructor
{
    self.instructions = []
    self.debug_hints = []
    self.terminator_kind = __gml_op_retundefined
    self.terminated = false;
    self.next_block_ids = []
    
    self.cur_debug_hint = undefined;
    
    static SetTerminator = function (mnemonic, next_block_ids)
    {
    	if (self.terminated)
    		return;
    		
    	self.terminated = true;
    	self.terminator_kind = mnemonic
    	self.next_block_ids = next_block_ids
    }
    
    static Emit = function (mnemonic, parameters)
    {
    	var i = gml_compiler_build_instruction(mnemonic, parameters);
        array_push(self.instructions, {
        	data: i,
        	debug_hint: self.cur_debug_hint,
        })
        self.cur_debug_hint = undefined;
    }
    
    static EmitDebugHint = function (line, column)
    {
    	self.cur_debug_hint = {
    		line,
    		column,
    	}
    }
}

function gmlAssembler() constructor
{
    self.blocks = []
    self.current_block = undefined
    
    self.break_stack = []
    self.continue_stack = []
    
    self.locals = {};
    self.locals_len = 0;
    
    self.trycatch_depth = 0;
    
    // this language is full of hacks
    // this whole language is a hack
    // whoever designed GML was under substance abuse
    self.inside_of_static_declaration = false;
    
    static CreateBlock = function ()
    {
    	var ind = array_length(self.blocks)
    	array_push(self.blocks, new gmlFlowBlock());
    	return ind;
    }
    static SelectBlock = function (block_id)
    {
    	var block = self.blocks[block_id]
    	self.current_block = block;
    }
    static Emit = function (mnemonic, params = undefined)
    {
    	if is(mnemonic, __gml_op_pushlocal, __gml_op_setlocal, __gml_op_setlocal_nullish)
    	{
	    	// there could be a better place to put this but...
	    	// I don't care!
    		params[0] = self.GetLocalID(params[0])
    	}
    	
    	self.current_block.Emit(mnemonic, params ?? [])
    }
    static EmitDebugHint = function (line, column)
    {
    	self.current_block.EmitDebugHint(line, column);
    }
    
    static ConnectBlock = function (terminator_mnemonic, target_block_ids)
    {
    	self.current_block.SetTerminator(terminator_mnemonic, target_block_ids)
    }
    
    static BreakStackPeek = function ()
    {
    	return array_last(self.break_stack)
    }
    static ContinueStackPeek = function ()
    {
    	return array_last(self.continue_stack)
    }
    static BreakStackPush = function (exit_block_id)
	{
	    array_push(self.break_stack, { block_id: exit_block_id, trycatch_depth: self.trycatch_depth });
	}
    static BreakStackPop = function ()
    {
    	array_pop(self.break_stack)
    }
    static ContinueStackPush = function (continue_block_id)
	{
	    array_push(self.continue_stack, { block_id: continue_block_id, trycatch_depth: self.trycatch_depth });
	}
    static ContinueStackPop = function ()
    {
    	array_pop(self.continue_stack)
    }
    
    static IsLocal = function (vname)
	{
		return struct_exists(self.locals, vname)
	}
	
	static IsStatic = function (vname)
	{
		return struct_exists(self.locals, vname) && self.locals[$ vname].is_static
	}
	
	static PushLocal = function (vname, is_static = false)
	{
		if self.IsLocal(vname)
			return;
			
		var _id = self.locals_len++;
		self.locals[$ vname] = 
		{
			id: _id,
			is_static,
		}
		
		return _id;
	}
	
	static GetLocalID = function (vname)
	{
		return self.locals[$ vname].id
	}
	
	static GetLocalsNametable = function ()
	{
		var _table = array_create(self.locals_len)
		var vnames = struct_get_names(self.locals)
		for (var i = 0; i < array_length(vnames); i++)
		{
			var vname = vnames[i], info = self.locals[$ vname];
			_table[info.id] = vname;
		}
		
		return _table;
	}
	
	static GetStaticIDs = function ()
	{
		var _table = []
		var vnames = struct_get_names(self.locals)
		for (var i = 0; i < array_length(vnames); i++)
		{
			var vname = vnames[i], info = self.locals[$ vname];
			if (info.is_static)
				array_push(_table, info.id)
		}
		
		return _table;
	}
    
    static Assemble = function (compiler)
    {
        var num_blocks = array_length(self.blocks);
        var block_offsets = array_create(num_blocks, 0);
        var cursor = 0;
    
        for (var i = 0; i < num_blocks; i++)
        {
            // give every block a starting offset
            block_offsets[i] = cursor;
            var blk = self.blocks[i];
            cursor += array_length(blk.instructions);
    
            // jank
            var targets = blk.next_block_ids;
            var t_count = array_length(targets);
            var first_target = t_count == 0 ? -1 : targets[0]
    
            if (blk.terminator_kind == __gml_op_jump)
            {
            	if (first_target == -1)
            		throw $"Malformed jump instruction: {targets}";
            		
                // only increment the cursor if we need a jump to that block
                // else, if the block is our direct neighbor, stay at the same base offset
                if (first_target != i + 1)
                    cursor ++;
            }
            else if is(blk.terminator_kind, __gml_op_branch_true, __gml_op_branch_false)
            {
                cursor ++; // the conditional branch itself
                if (t_count > 1 && targets[1] != i + 1)
                    cursor ++; // trailing jump only if else/fallthrough isn't i + 1
            }
            else
            {
                cursor ++; // ret, throw, etc.
            }
        }
    
        // emit flat instructions with resolved jump offsets
        var bytecode = [], debug_hints = [];
        for (var i = 0; i < num_blocks; i++)
        {
            var blk = self.blocks[i];
            var insts = blk.instructions;
            for (var j = 0; j < array_length(insts); j++)
            {
            	var instdata = insts[j], inst = instdata.data, debughint = instdata.debug_hint;
            	
            	// if this instruction has a debug hint, add it ehre
            	if !is_undefined(debughint)
            		debug_hints[array_length(bytecode)] = debughint;
            	
            	if (inst[0] == __gml_op_trycatch_push)
            	{
            		// this particular guy takes a block offset
            		inst[1] = block_offsets[inst[1]];
            	}
            	// It would probably be better for me to do a preceding "Scan" step
            	// where the compiler quickly scans and collects names to know how to output stuff
            	// correctly the first time :/
            	// I am not adding anything more here since its too much jank even for me
            	else if (inst[0] == __gml_op_setvar && compiler.HasGlobalName(inst[1]))
            	{
            		// we are performing an assignment on a global that has been explicitly declared
            		// using globalvar
            		// this is the only case where it behaves like a global set
            		inst[0] = __gml_op_setglobal;
            	}
            	else if (inst[0] == __gml_op_pushvar && compiler.HasGlobalName(inst[1]))
            	{
            		// same idea here
            		inst[0] = __gml_op_pushglobal;
            	}
            	
            	// Blacklisting must be done here (at the last minute stage) so thats one thing that actually belongs here
            	if compiler.HasBlacklist()
            	{
	            	if inst[0] == __gml_op_pushconst
	            		compiler.AssertConstant(inst[1])
	            	// Plant guard opcodes in here
            		else if inst[0] == __gml_op_call inst[0] = __gml_guardedop_call
            		else if inst[0] == __gml_op_callmethod inst[0] = __gml_guardedop_callmethod
            		else if inst[0] == __gml_op_callnew inst[0] = __gml_guardedop_callnew
            		else if inst[0] == __gml_op_pushenv inst[0] = __gml_guardedop_pushenv
            	}
                array_push(bytecode, inst);
            }
    
            var targets = blk.next_block_ids;
            var t_count = array_length(targets);
            var first_target = t_count == 0 ? -1 : targets[0]
    
            if (blk.terminator_kind == __gml_op_jump)
            {
                if (first_target != i + 1 && first_target != -1)
                {
                    array_push(bytecode, [__gml_op_jump, block_offsets[first_target]]);
                }
            }
            else if is(blk.terminator_kind, __gml_op_branch_true, __gml_op_branch_false)
            {
            	var instr = [blk.terminator_kind, block_offsets[first_target]]
                array_push(bytecode, instr);
                if (t_count > 1 && targets[1] != i + 1)
                {
                    array_push(bytecode, [__gml_op_jump, block_offsets[targets[1]]]);
                }
            }
            else
            {
                array_push(bytecode, [blk.terminator_kind]);
            }
        }
    
        return { bytecode, debug_hints };
    }
    
    static DebugBlocks = function ()
	{
	    for (var i = 0; i < array_length(self.blocks); i++)
	    {
	        var blk = self.blocks[i];
	        trace($"Block #{i}:");
	
	        __gml_print_instructions(blk.instructions);
	
	        // format terminator & target block IDs
	        var term_str = script_get_name(blk.terminator_kind);
	        var targets_str = "";
	        for (var t = 0; t < array_length(blk.next_block_ids); t++)
	        {
	            targets_str += (t > 0 ? ", " : " -> ") + $"Block #{blk.next_block_ids[t]}";
	        }
	
	        trace($"    TERM: {term_str}{targets_str}");
	    }
	    trace("=======================");
	}
}

function gmlCompiledProgram(blacklist) constructor
{
    self.scripts = {}
    self.globals_names = [];
    self.blacklist = blacklist;
    
    if !is_undefined(blacklist) && !blacklist.is_fruitful
    	self.blacklist = undefined; // null out the blacklist if it doesnt actually contain anything
    
    static __TryCreate = function (scriptname)
    {
    	if !struct_exists(self.scripts, scriptname)
    		self.scripts[$ scriptname] = {};
    }
    
    static SetMetadata = function (scriptname, arg_ids, is_constructor)
    {
    	self.__TryCreate(scriptname);
    	
    	var _script = self.scripts[$ scriptname];
    	_script.arg_ids = arg_ids
    	_script.is_constructor = is_constructor
    }
    
    static SetData = function (scriptname, code, localnames, local_staticids, debug_hints)
    {
    	self.__TryCreate(scriptname);
    	
    	var locals_len = array_length(localnames);
    	var _script = self.scripts[$ scriptname];
    	
        _script.code = code;
        _script.vm_statics =
        {
        	struct: {}, // actual static struct
        	attendance: {}, // which ones exist (for push static is set)
        };
        _script.localnames = localnames;
        _script.local_staticids = local_staticids;
        _script.locals_len = locals_len;
        _script.debug_hints = debug_hints;
    }
    
    static GetData = function (scriptname)
    {
        return self.scripts[$ scriptname]
    }
    
    static Has = function (scriptname)
    {
    	return struct_exists(self.scripts, scriptname)
    }
    
    static DebugData = function (scriptname)
    {
    	var code = self.GetData(scriptname).code;
    	var _globlen = array_length(self.globals_names);
    	trace($"================ GLOBAL VARIABLES {_globlen} ===============");
    	for (var i = 0; i < _globlen; i++)
    		trace(self.globals_names[i])
    	trace("================ CODE ===============");
    	__gml_print_instructions(code);
    }
}

function gmlCompilerOptions(blacklist = undefined) constructor
{
	self.blacklist = blacklist;
}
function gmlCompiler(options) constructor
{
	self.asm = new gmlAssembler();
	self.script_name = ""
	
	self.script_asms = {};
	self.temp_id = 0;
	
	self.programdata = new gmlCompiledProgram(options.blacklist)
	
	static DebugScripts = function ()
	{
	    struct_foreach(self.script_asms, function (key, value)
	    {
	        trace($"=== FLOW FOR {key} ===")
	        value.DebugBlocks();
	    })
	}
	
	static CreateScript = function (name)
	{
	    if (struct_exists(self.script_asms, name))
	        throw "Script already exists..."
	    
	    var assembler = new gmlAssembler();
	    self.script_asms[$ name] = assembler;
	    
	    var main_block = assembler.CreateBlock();
	    assembler.SelectBlock(main_block);
	    
	    return name;
	}
	
	static SelectScript = function (name)
	{
	    var _oldname = self.script_name;
	    self.asm = self.script_asms[$ name]
	    self.script_name = name
	    
	    return _oldname;
	}
	
	static AddGlobalName = function (globalname)
	{
		array_push(self.programdata.globals_names, globalname);
	}
	static HasGlobalName = function (globalname)
	{
		// JANK o(n) but whatever
		return array_contains(self.programdata.globals_names, globalname);
	}
	
	static AssertConstant = function (constant)
	{
		var _blacklist = self.programdata.blacklist;
		if is_undefined(_blacklist)
			return;
			
		if (!_blacklist.IsAllowed(constant))
			throw $"Compiler has blacklisted a constant ahead-of-time"
	}
	
	static HasBlacklist = function ()
	{
		var _blacklist = self.programdata.blacklist;
		return !is_undefined(_blacklist);
	}
	
	static Compile = function  (program)
	{
	    self.CreateScript("$")
	    self.SelectScript("$")
	    
	    program.Compile(self)
	    
	    var _len = struct_names_count(self.script_asms);
	    var _scpt_keys = struct_get_names(self.script_asms)
	    for (var i = 0; i < _len; i++)
	    {
	        var _scpt_name = _scpt_keys[i]
	        var _scpt_asm = self.script_asms[$ _scpt_name]
	        var assembled = _scpt_asm.Assemble(self);
	        
	        self.programdata.SetData(_scpt_name, assembled.bytecode, _scpt_asm.GetLocalsNametable(), _scpt_asm.GetStaticIDs(), assembled.debug_hints);
	    }
	    
	    return self.programdata;
	}
}

function gml_compile(AST, options = undefined)
{
	if !is_undefined(options) && !is_instanceof(options, gmlCompilerOptions)
		throw "gml_compile: Invalid value passed in as compiler options."
	
	var compiler = new gmlCompiler(options ?? new gmlCompilerOptions());
	var data = compiler.Compile(AST.top);
	return data;
}
#endregion compiler

#region constants
// If you get an error about something not being found here, that means this constant isn't supported on your GameMaker version
// Just comment it out or replace the value with "undefined"
function __gml_init_constants()
{
	__gml.vm_constants = {
	    "sprite_add_ext_error_unknown": sprite_add_ext_error_unknown,
	    "sprite_add_ext_error_cancelled": sprite_add_ext_error_cancelled,
	    "sprite_add_ext_error_spritenotfound": sprite_add_ext_error_spritenotfound,
	    "sprite_add_ext_error_loadfailed": sprite_add_ext_error_loadfailed,
	    "sprite_add_ext_error_decompressfailed": sprite_add_ext_error_decompressfailed,
	    "sprite_add_ext_error_setupfailed": sprite_add_ext_error_setupfailed,
	    "video_format_rgba": video_format_rgba,
	    "video_format_yuv": video_format_yuv,
	    "video_status_closed": video_status_closed,
	    "video_status_preparing": video_status_preparing,
	    "video_status_playing": video_status_playing,
	    "video_status_paused": video_status_paused,
	    "ps5_share_feature_video_recording": ps5_share_feature_video_recording,
	    "ps5_share_feature_screenshot": ps5_share_feature_screenshot,
	    "ps5_share_feature_broadcast": ps5_share_feature_broadcast,
	    "ps5_share_feature_remote_play": ps5_share_feature_remote_play,
	    "ps5_share_feature_shareplay": ps5_share_feature_shareplay,
	    "ps5_share_feature_screenshare": ps5_share_feature_screenshare,
	    "ps5_share_feature_all": ps5_share_feature_all,
	    "ps5_gamepad_vibration_mode_advanced": ps5_gamepad_vibration_mode_advanced,
	    "ps5_gamepad_vibration_mode_compatible": ps5_gamepad_vibration_mode_compatible,
	    "ps5_gamepad_trigger_effect_state_off": ps5_gamepad_trigger_effect_state_off,
	    "ps5_gamepad_trigger_effect_state_feedback_standby": ps5_gamepad_trigger_effect_state_feedback_standby,
	    "ps5_gamepad_trigger_effect_state_feedback_active": ps5_gamepad_trigger_effect_state_feedback_active,
	    "ps5_gamepad_trigger_effect_state_weapon_standby": ps5_gamepad_trigger_effect_state_weapon_standby,
	    "ps5_gamepad_trigger_effect_state_weapon_pulling": ps5_gamepad_trigger_effect_state_weapon_pulling,
	    "ps5_gamepad_trigger_effect_state_weapon_fired": ps5_gamepad_trigger_effect_state_weapon_fired,
	    "ps5_gamepad_trigger_effect_state_vibration_standby": ps5_gamepad_trigger_effect_state_vibration_standby,
	    "ps5_gamepad_trigger_effect_state_vibration_active": ps5_gamepad_trigger_effect_state_vibration_active,
	    "ps5_gamepad_trigger_effect_state_intercepted": ps5_gamepad_trigger_effect_state_intercepted,
	    "ps5_fileerror_nospace": ps5_fileerror_nospace,
	    "psn_webapi_get": psn_webapi_get,
	    "psn_webapi_post": psn_webapi_post,
	    "psn_webapi_put": psn_webapi_put,
	    "psn_webapi_delete": psn_webapi_delete,
	    "xboxlive_achievement_filter_all_players": xboxlive_achievement_filter_all_players,
	    "xboxlive_achievement_filter_friends_only": xboxlive_achievement_filter_friends_only,
	    "xboxlive_achievement_filter_favorites_only": xboxlive_achievement_filter_favorites_only,
	    "xboxlive_achievement_filter_friends_alt": xboxlive_achievement_filter_friends_alt,
	    "xboxlive_achievement_filter_favorites_alt": xboxlive_achievement_filter_favorites_alt,
	    //"self": self,
	    //"other": other,
	    "all": all,
	    "noone": noone,
	    "true": true,
	    "false": false,
        "undefined": undefined,
        "NaN": NaN,
	    "pi": pi,
	    "infinity": infinity,
	    "pointer_null": pointer_null,
	    "pointer_invalid": pointer_invalid,
	    "pr_pointlist": pr_pointlist,
	    "pr_linelist": pr_linelist,
	    "pr_linestrip": pr_linestrip,
	    "pr_trianglelist": pr_trianglelist,
	    "pr_trianglestrip": pr_trianglestrip,
	    "pr_trianglefan": pr_trianglefan,
	    "c_aqua": c_aqua,
	    "c_black": c_black,
	    "c_blue": c_blue,
	    "c_dkgray": c_dkgray,
	    "c_dkgrey": c_dkgrey,
	    "c_fuchsia": c_fuchsia,
	    "c_gray": c_gray,
	    "c_grey": c_grey,
	    "c_green": c_green,
	    "c_lime": c_lime,
	    "c_ltgray": c_ltgray,
	    "c_ltgrey": c_ltgrey,
	    "c_maroon": c_maroon,
	    "c_navy": c_navy,
	    "c_olive": c_olive,
	    "c_purple": c_purple,
	    "c_red": c_red,
	    "c_silver": c_silver,
	    "c_teal": c_teal,
	    "c_white": c_white,
	    "c_yellow": c_yellow,
	    "c_orange": c_orange,
	    //"bm_complex": bm_complex,
	    "bm_normal": bm_normal,
	    "bm_add": bm_add,
	    "bm_max": bm_max,
	    "bm_subtract": bm_subtract,
	    "bm_min": bm_min,
	    "bm_reverse_subtract": bm_reverse_subtract,
	    "bm_zero": bm_zero,
	    "bm_one": bm_one,
	    "bm_src_color": bm_src_color,
	    "bm_inv_src_color": bm_inv_src_color,
	    "bm_src_colour": bm_src_colour,
	    "bm_inv_src_colour": bm_inv_src_colour,
	    "bm_src_alpha": bm_src_alpha,
	    "bm_inv_src_alpha": bm_inv_src_alpha,
	    "bm_dest_alpha": bm_dest_alpha,
	    "bm_inv_dest_alpha": bm_inv_dest_alpha,
	    "bm_dest_color": bm_dest_color,
	    "bm_inv_dest_color": bm_inv_dest_color,
	    "bm_dest_colour": bm_dest_colour,
	    "bm_inv_dest_colour": bm_inv_dest_colour,
	    "bm_src_alpha_sat": bm_src_alpha_sat,
	    "bm_eq_add": bm_eq_add,
	    "bm_eq_max": bm_eq_max,
	    "bm_eq_subtract": bm_eq_subtract,
	    "bm_eq_min": bm_eq_min,
	    "bm_eq_reverse_subtract": bm_eq_reverse_subtract,
	    "tf_point": tf_point,
	    "tf_linear": tf_linear,
	    "tf_anisotropic": tf_anisotropic,
	    "mip_off": mip_off,
	    "mip_on": mip_on,
	    "mip_markedonly": mip_markedonly,
	    "audio_falloff_none": audio_falloff_none,
	    "audio_falloff_inverse_distance": audio_falloff_inverse_distance,
	    "audio_falloff_inverse_distance_clamped": audio_falloff_inverse_distance_clamped,
	    "audio_falloff_inverse_distance_scaled": audio_falloff_inverse_distance_scaled,
	    "audio_falloff_linear_distance": audio_falloff_linear_distance,
	    "audio_falloff_linear_distance_clamped": audio_falloff_linear_distance_clamped,
	    "audio_falloff_exponent_distance": audio_falloff_exponent_distance,
	    "audio_falloff_exponent_distance_clamped": audio_falloff_exponent_distance_clamped,
	    "audio_falloff_exponent_distance_scaled": audio_falloff_exponent_distance_scaled,
	    "audio_old_system": audio_old_system,
	    "audio_new_system": audio_new_system,
	    "audio_mono": audio_mono,
	    "audio_stereo": audio_stereo,
	    "audio_3d": audio_3d,
	    "fa_left": fa_left,
	    "fa_center": fa_center,
	    "fa_right": fa_right,
	    "fa_top": fa_top,
	    "fa_middle": fa_middle,
	    "fa_bottom": fa_bottom,
	    "mb_any": mb_any,
	    "mb_none": mb_none,
	    "mb_left": mb_left,
	    "mb_right": mb_right,
	    "mb_middle": mb_middle,
	    "mb_side1": mb_side1,
	    "mb_side2": mb_side2,
	    "m_axisx": m_axisx,
	    "m_axisy": m_axisy,
	    "m_axisx_gui": m_axisx_gui,
	    "m_axisy_gui": m_axisy_gui,
	    "m_scroll_up": m_scroll_up,
	    "m_scroll_down": m_scroll_down,
	    "vk_nokey": vk_nokey,
	    "vk_anykey": vk_anykey,
	    "vk_enter": vk_enter,
	    "vk_return": vk_return,
	    "vk_shift": vk_shift,
	    "vk_control": vk_control,
	    "vk_alt": vk_alt,
	    "vk_escape": vk_escape,
	    "vk_space": vk_space,
	    "vk_backspace": vk_backspace,
	    "vk_tab": vk_tab,
	    "vk_pause": vk_pause,
	    "vk_printscreen": vk_printscreen,
	    "vk_left": vk_left,
	    "vk_right": vk_right,
	    "vk_up": vk_up,
	    "vk_down": vk_down,
	    "vk_home": vk_home,
	    "vk_end": vk_end,
	    "vk_delete": vk_delete,
	    "vk_insert": vk_insert,
	    "vk_pageup": vk_pageup,
	    "vk_pagedown": vk_pagedown,
	    "vk_f1": vk_f1,
	    "vk_f2": vk_f2,
	    "vk_f3": vk_f3,
	    "vk_f4": vk_f4,
	    "vk_f5": vk_f5,
	    "vk_f6": vk_f6,
	    "vk_f7": vk_f7,
	    "vk_f8": vk_f8,
	    "vk_f9": vk_f9,
	    "vk_f10": vk_f10,
	    "vk_f11": vk_f11,
	    "vk_f12": vk_f12,
	    "vk_numpad0": vk_numpad0,
	    "vk_numpad1": vk_numpad1,
	    "vk_numpad2": vk_numpad2,
	    "vk_numpad3": vk_numpad3,
	    "vk_numpad4": vk_numpad4,
	    "vk_numpad5": vk_numpad5,
	    "vk_numpad6": vk_numpad6,
	    "vk_numpad7": vk_numpad7,
	    "vk_numpad8": vk_numpad8,
	    "vk_numpad9": vk_numpad9,
	    "vk_divide": vk_divide,
	    "vk_multiply": vk_multiply,
	    "vk_subtract": vk_subtract,
	    "vk_add": vk_add,
	    "vk_decimal": vk_decimal,
	    "vk_lshift": vk_lshift,
	    "vk_lcontrol": vk_lcontrol,
	    "vk_lalt": vk_lalt,
	    "vk_rshift": vk_rshift,
	    "vk_rcontrol": vk_rcontrol,
	    "vk_ralt": vk_ralt,
	    "gp_face1": gp_face1,
	    "gp_face2": gp_face2,
	    "gp_face3": gp_face3,
	    "gp_face4": gp_face4,
	    "gp_shoulderl": gp_shoulderl,
	    "gp_shoulderr": gp_shoulderr,
	    "gp_shoulderlb": gp_shoulderlb,
	    "gp_shoulderrb": gp_shoulderrb,
	    "gp_select": gp_select,
	    "gp_start": gp_start,
	    "gp_stickl": gp_stickl,
	    "gp_stickr": gp_stickr,
	    "gp_padu": gp_padu,
	    "gp_padd": gp_padd,
	    "gp_padl": gp_padl,
	    "gp_padr": gp_padr,
	    "gp_axislh": gp_axislh,
	    "gp_axislv": gp_axislv,
	    "gp_axisrh": gp_axisrh,
	    "gp_axisrv": gp_axisrv,
	    "gp_axis_acceleration_x": gp_axis_acceleration_x,
	    "gp_axis_acceleration_y": gp_axis_acceleration_y,
	    "gp_axis_acceleration_z": gp_axis_acceleration_z,
	    "gp_axis_angular_velocity_x": gp_axis_angular_velocity_x,
	    "gp_axis_angular_velocity_y": gp_axis_angular_velocity_y,
	    "gp_axis_angular_velocity_z": gp_axis_angular_velocity_z,
	    "gp_axis_orientation_x": gp_axis_orientation_x,
	    "gp_axis_orientation_y": gp_axis_orientation_y,
	    "gp_axis_orientation_z": gp_axis_orientation_z,
	    "gp_axis_orientation_w": gp_axis_orientation_w,
	    "gp_home": gp_home,
	    "gp_extra1": gp_extra1,
	    "gp_extra2": gp_extra2,
	    "gp_extra3": gp_extra3,
	    "gp_extra4": gp_extra4,
	    "gp_paddler": gp_paddler,
	    "gp_paddlel": gp_paddlel,
	    "gp_paddlerb": gp_paddlerb,
	    "gp_paddlelb": gp_paddlelb,
	    "gp_touchpadbutton": gp_touchpadbutton,
	    "gp_extra5": gp_extra5,
	    "gp_extra6": gp_extra6,
	    "time_source_global": time_source_global,
	    "time_source_game": time_source_game,
	    "time_source_units_seconds": time_source_units_seconds,
	    "time_source_units_frames": time_source_units_frames,
	    "time_source_expire_nearest": time_source_expire_nearest,
	    "time_source_expire_after": time_source_expire_after,
	    "time_source_state_initial": time_source_state_initial,
	    "time_source_state_active": time_source_state_active,
	    "time_source_state_paused": time_source_state_paused,
	    "time_source_state_stopped": time_source_state_stopped,
	    "debug_input_filter_mouse": debug_input_filter_mouse,
	    "debug_input_filter_touch": debug_input_filter_touch,
	    "debug_input_filter_keyboard": debug_input_filter_keyboard,
	    "ev_create": ev_create,
	    "ev_destroy": ev_destroy,
	    "ev_step": ev_step,
	    "ev_alarm": ev_alarm,
	    "ev_keyboard": ev_keyboard,
	    "ev_mouse": ev_mouse,
	    "ev_collision": ev_collision,
	    "ev_other": ev_other,
	    "ev_draw": ev_draw,
	    "ev_keypress": ev_keypress,
	    "ev_keyrelease": ev_keyrelease,
	    "ev_trigger": ev_trigger,
	    "ev_cleanup": ev_cleanup,
	    "ev_gesture": ev_gesture,
	    //"ev_pre_create": ev_pre_create,
	    "ev_left_button": ev_left_button,
	    "ev_right_button": ev_right_button,
	    "ev_middle_button": ev_middle_button,
	    "ev_no_button": ev_no_button,
	    "ev_left_press": ev_left_press,
	    "ev_right_press": ev_right_press,
	    "ev_middle_press": ev_middle_press,
	    "ev_left_release": ev_left_release,
	    "ev_right_release": ev_right_release,
	    "ev_middle_release": ev_middle_release,
	    "ev_mouse_enter": ev_mouse_enter,
	    "ev_mouse_leave": ev_mouse_leave,
	    //"ev_global_press": ev_global_press,
	    //"ev_global_release": ev_global_release,
	    "ev_joystick1_left": ev_joystick1_left,
	    "ev_joystick1_right": ev_joystick1_right,
	    "ev_joystick1_up": ev_joystick1_up,
	    "ev_joystick1_down": ev_joystick1_down,
	    "ev_joystick1_button1": ev_joystick1_button1,
	    "ev_joystick1_button2": ev_joystick1_button2,
	    "ev_joystick1_button3": ev_joystick1_button3,
	    "ev_joystick1_button4": ev_joystick1_button4,
	    "ev_joystick1_button5": ev_joystick1_button5,
	    "ev_joystick1_button6": ev_joystick1_button6,
	    "ev_joystick1_button7": ev_joystick1_button7,
	    "ev_joystick1_button8": ev_joystick1_button8,
	    "ev_joystick2_left": ev_joystick2_left,
	    "ev_joystick2_right": ev_joystick2_right,
	    "ev_joystick2_up": ev_joystick2_up,
	    "ev_joystick2_down": ev_joystick2_down,
	    "ev_joystick2_button1": ev_joystick2_button1,
	    "ev_joystick2_button2": ev_joystick2_button2,
	    "ev_joystick2_button3": ev_joystick2_button3,
	    "ev_joystick2_button4": ev_joystick2_button4,
	    "ev_joystick2_button5": ev_joystick2_button5,
	    "ev_joystick2_button6": ev_joystick2_button6,
	    "ev_joystick2_button7": ev_joystick2_button7,
	    "ev_joystick2_button8": ev_joystick2_button8,
	    "ev_global_left_button": ev_global_left_button,
	    "ev_global_right_button": ev_global_right_button,
	    "ev_global_middle_button": ev_global_middle_button,
	    "ev_global_left_press": ev_global_left_press,
	    "ev_global_right_press": ev_global_right_press,
	    "ev_global_middle_press": ev_global_middle_press,
	    "ev_global_left_release": ev_global_left_release,
	    "ev_global_right_release": ev_global_right_release,
	    "ev_global_middle_release": ev_global_middle_release,
	    "ev_mouse_wheel_up": ev_mouse_wheel_up,
	    "ev_mouse_wheel_down": ev_mouse_wheel_down,
	    "ev_outside": ev_outside,
	    "ev_boundary": ev_boundary,
	    "ev_game_start": ev_game_start,
	    "ev_game_end": ev_game_end,
	    "ev_room_start": ev_room_start,
	    "ev_room_end": ev_room_end,
	    "ev_no_more_lives": ev_no_more_lives,
	    "ev_animation_end": ev_animation_end,
	    "ev_end_of_path": ev_end_of_path,
	    "ev_no_more_health": ev_no_more_health,
	    "ev_user0": ev_user0,
	    "ev_user1": ev_user1,
	    "ev_user2": ev_user2,
	    "ev_user3": ev_user3,
	    "ev_user4": ev_user4,
	    "ev_user5": ev_user5,
	    "ev_user6": ev_user6,
	    "ev_user7": ev_user7,
	    "ev_user8": ev_user8,
	    "ev_user9": ev_user9,
	    "ev_user10": ev_user10,
	    "ev_user11": ev_user11,
	    "ev_user12": ev_user12,
	    "ev_user13": ev_user13,
	    "ev_user14": ev_user14,
	    "ev_user15": ev_user15,
	    //"ev_close_button": ev_close_button,
	    "ev_outside_view0": ev_outside_view0,
	    "ev_outside_view1": ev_outside_view1,
	    "ev_outside_view2": ev_outside_view2,
	    "ev_outside_view3": ev_outside_view3,
	    "ev_outside_view4": ev_outside_view4,
	    "ev_outside_view5": ev_outside_view5,
	    "ev_outside_view6": ev_outside_view6,
	    "ev_outside_view7": ev_outside_view7,
	    "ev_boundary_view0": ev_boundary_view0,
	    "ev_boundary_view1": ev_boundary_view1,
	    "ev_boundary_view2": ev_boundary_view2,
	    "ev_boundary_view3": ev_boundary_view3,
	    "ev_boundary_view4": ev_boundary_view4,
	    "ev_boundary_view5": ev_boundary_view5,
	    "ev_boundary_view6": ev_boundary_view6,
	    "ev_boundary_view7": ev_boundary_view7,
	    "ev_animation_update": ev_animation_update,
	    "ev_animation_event": ev_animation_event,
	    "ev_web_image_load": ev_web_image_load,
	    "ev_web_sound_load": ev_web_sound_load,
	    "ev_web_async": ev_web_async,
	    "ev_dialog_async": ev_dialog_async,
	    "ev_web_iap": ev_web_iap,
	    "ev_web_cloud": ev_web_cloud,
	    "ev_web_networking": ev_web_networking,
	    "ev_web_steam": ev_web_steam,
	    "ev_social": ev_social,
	    "ev_push_notification": ev_push_notification,
	    "ev_audio_recording": ev_audio_recording,
	    "ev_audio_playback": ev_audio_playback,
	    "ev_system_event": ev_system_event,
	    "ev_broadcast_message": ev_broadcast_message,
	    "ev_audio_playback_ended": ev_audio_playback_ended,
	    "ev_async_web_image_load": ev_async_web_image_load,
	    "ev_async_web": ev_async_web,
	    "ev_async_dialog": ev_async_dialog,
	    "ev_async_web_iap": ev_async_web_iap,
	    "ev_async_web_cloud": ev_async_web_cloud,
	    "ev_async_web_networking": ev_async_web_networking,
	    "ev_async_web_steam": ev_async_web_steam,
	    "ev_async_social": ev_async_social,
	    "ev_async_push_notification": ev_async_push_notification,
	    "ev_async_save_load": ev_async_save_load,
	    "ev_async_audio_recording": ev_async_audio_recording,
	    "ev_async_audio_playback": ev_async_audio_playback,
	    "ev_async_system_event": ev_async_system_event,
	    "ev_async_audio_playback_ended": ev_async_audio_playback_ended,
	    "ev_step_normal": ev_step_normal,
	    "ev_step_begin": ev_step_begin,
	    "ev_step_end": ev_step_end,
	    "ev_gui": ev_gui,
	    "ev_draw_begin": ev_draw_begin,
	    "ev_draw_end": ev_draw_end,
	    "ev_gui_begin": ev_gui_begin,
	    "ev_gui_end": ev_gui_end,
	    "ev_draw_pre": ev_draw_pre,
	    "ev_draw_post": ev_draw_post,
	    "ev_draw_normal": ev_draw_normal,
	    "ev_gesture_tap": ev_gesture_tap,
	    "ev_gesture_double_tap": ev_gesture_double_tap,
	    "ev_gesture_drag_start": ev_gesture_drag_start,
	    "ev_gesture_dragging": ev_gesture_dragging,
	    "ev_gesture_drag_end": ev_gesture_drag_end,
	    "ev_gesture_flick": ev_gesture_flick,
	    "ev_gesture_pinch_start": ev_gesture_pinch_start,
	    "ev_gesture_pinch_in": ev_gesture_pinch_in,
	    "ev_gesture_pinch_out": ev_gesture_pinch_out,
	    "ev_gesture_pinch_end": ev_gesture_pinch_end,
	    "ev_gesture_rotate_start": ev_gesture_rotate_start,
	    "ev_gesture_rotating": ev_gesture_rotating,
	    "ev_gesture_rotate_end": ev_gesture_rotate_end,
	    "ev_global_gesture_tap": ev_global_gesture_tap,
	    "ev_global_gesture_double_tap": ev_global_gesture_double_tap,
	    "ev_global_gesture_drag_start": ev_global_gesture_drag_start,
	    "ev_global_gesture_dragging": ev_global_gesture_dragging,
	    "ev_global_gesture_drag_end": ev_global_gesture_drag_end,
	    "ev_global_gesture_flick": ev_global_gesture_flick,
	    "ev_global_gesture_pinch_start": ev_global_gesture_pinch_start,
	    "ev_global_gesture_pinch_in": ev_global_gesture_pinch_in,
	    "ev_global_gesture_pinch_out": ev_global_gesture_pinch_out,
	    "ev_global_gesture_pinch_end": ev_global_gesture_pinch_end,
	    "ev_global_gesture_rotate_start": ev_global_gesture_rotate_start,
	    "ev_global_gesture_rotating": ev_global_gesture_rotating,
	    "ev_global_gesture_rotate_end": ev_global_gesture_rotate_end,
	    "ty_real": ty_real,
	    "ty_string": ty_string,
	    "dll_cdecl": dll_cdecl,
	    "dll_stdcall": dll_stdcall,
	    "fa_none": fa_none,
	    "fa_readonly": fa_readonly,
	    "fa_hidden": fa_hidden,
	    "fa_sysfile": fa_sysfile,
	    "fa_volumeid": fa_volumeid,
	    "fa_directory": fa_directory,
	    "fa_archive": fa_archive,
	    "cr_default": cr_default,
	    "cr_none": cr_none,
	    "cr_arrow": cr_arrow,
	    "cr_cross": cr_cross,
	    "cr_beam": cr_beam,
	    "cr_size_nesw": cr_size_nesw,
	    "cr_size_ns": cr_size_ns,
	    "cr_size_nwse": cr_size_nwse,
	    "cr_size_we": cr_size_we,
	    "cr_uparrow": cr_uparrow,
	    "cr_hourglass": cr_hourglass,
	    "cr_drag": cr_drag,
	    "cr_appstart": cr_appstart,
	    "cr_handpoint": cr_handpoint,
	    "cr_size_all": cr_size_all,
	    "pt_shape_pixel": pt_shape_pixel,
	    "pt_shape_disk": pt_shape_disk,
	    "pt_shape_square": pt_shape_square,
	    "pt_shape_line": pt_shape_line,
	    "pt_shape_star": pt_shape_star,
	    "pt_shape_circle": pt_shape_circle,
	    "pt_shape_ring": pt_shape_ring,
	    "pt_shape_sphere": pt_shape_sphere,
	    "pt_shape_flare": pt_shape_flare,
	    "pt_shape_spark": pt_shape_spark,
	    "pt_shape_explosion": pt_shape_explosion,
	    "pt_shape_cloud": pt_shape_cloud,
	    "pt_shape_smoke": pt_shape_smoke,
	    "pt_shape_snow": pt_shape_snow,
	    "ps_distr_linear": ps_distr_linear,
	    "ps_distr_gaussian": ps_distr_gaussian,
	    "ps_distr_invgaussian": ps_distr_invgaussian,
	    "ps_shape_rectangle": ps_shape_rectangle,
	    "ps_shape_ellipse": ps_shape_ellipse,
	    "ps_shape_diamond": ps_shape_diamond,
	    "ps_shape_line": ps_shape_line,
	    /*"ps_force_constant": ps_force_constant,
	    "ps_force_linear": ps_force_linear,
	    "ps_force_quadratic": ps_force_quadratic,
	    "ps_deflect_vertical": ps_deflect_vertical,
	    "ps_deflect_horizontal": ps_deflect_horizontal,
	    "ps_change_all": ps_change_all,
	    "ps_change_shape": ps_change_shape,
	    "ps_change_motion": ps_change_motion,*/
	    "ps_mode_stream": ps_mode_stream,
	    "ps_mode_burst": ps_mode_burst,
	    "ef_explosion": ef_explosion,
	    "ef_ring": ef_ring,
	    "ef_ellipse": ef_ellipse,
	    "ef_firework": ef_firework,
	    "ef_smoke": ef_smoke,
	    "ef_smokeup": ef_smokeup,
	    "ef_star": ef_star,
	    "ef_spark": ef_spark,
	    "ef_flare": ef_flare,
	    "ef_cloud": ef_cloud,
	    "ef_rain": ef_rain,
	    "ef_snow": ef_snow,
	    "display_landscape": display_landscape,
	    "display_portrait": display_portrait,
	    "display_landscape_flipped": display_landscape_flipped,
	    "display_portrait_flipped": display_portrait_flipped,
	    "os_unknown": os_unknown,
	    "os_win32": os_win32,
	    "os_windows": os_windows,
	    "os_macosx": os_macosx,
	    //"os_psp": os_psp,
	    "os_ios": os_ios,
	    "os_android": os_android,
	    //"os_symbian": os_symbian,
	    "os_linux": os_linux,
	    "os_winphone": os_winphone,
	    //"os_tizen": os_tizen,
	    "os_win8native": os_win8native,
	    //"os_wiiu": os_wiiu,
	    //"os_3ds": os_3ds,
	    "os_psvita": os_psvita,
	    //"os_bb10": os_bb10,
	    "os_ps4": os_ps4,
	    "os_xboxone": os_xboxone,
	    "os_ps3": os_ps3,
	    //"os_xbox360": os_xbox360,
	    "os_uwp": os_uwp,
	    "os_tvos": os_tvos,
	    "os_switch": os_switch,
	    "os_ps5": os_ps5,
	    "os_xboxseriesxs": os_xboxseriesxs,
	    "os_gdk": os_gdk,
	    "os_operagx": os_operagx,
	    "os_gxgames": os_gxgames,
	    /*"os_llvm_win32": os_llvm_win32,
	    "os_llvm_macosx": os_llvm_macosx,
	    "os_llvm_psp": os_llvm_psp,
	    "os_llvm_ios": os_llvm_ios,
	    "os_llvm_android": os_llvm_android,
	    "os_llvm_symbian": os_llvm_symbian,
	    "os_llvm_linux": os_llvm_linux,
	    "os_llvm_winphone": os_llvm_winphone,*/
	    "browser_not_a_browser": browser_not_a_browser,
	    "browser_unknown": browser_unknown,
	    "browser_ie": browser_ie,
	    "browser_firefox": browser_firefox,
	    "browser_chrome": browser_chrome,
	    "browser_safari": browser_safari,
	    "browser_safari_mobile": browser_safari_mobile,
	    "browser_opera": browser_opera,
	    //"browser_android_default": browser_android_default,
	    "browser_windows_store": browser_windows_store,
	    "browser_tizen": browser_tizen,
	    "browser_ie_mobile": browser_ie_mobile,
	    "browser_edge": browser_edge,
	    "asset_unknown": asset_unknown,
	    "asset_object": asset_object,
	    "asset_sprite": asset_sprite,
	    "asset_sound": asset_sound,
	    "asset_room": asset_room,
	    "asset_tiles": asset_tiles,
	    "asset_path": asset_path,
	    "asset_script": asset_script,
	    "asset_font": asset_font,
	    "asset_timeline": asset_timeline,
	    "asset_shader": asset_shader,
	    "asset_sequence": asset_sequence,
	    "asset_animationcurve": asset_animationcurve,
	    "asset_particlesystem": asset_particlesystem,
	    "layer_type_unknown": layer_type_unknown,
	    "layer_type_room": layer_type_room,
	    "layer_type_ui_viewports": layer_type_ui_viewports,
	    "layer_type_ui_display": layer_type_ui_display,
	    "device_ios_unknown": device_ios_unknown,
	    "device_ios_iphone": device_ios_iphone,
	    "device_ios_iphone_retina": device_ios_iphone_retina,
	    "device_ios_ipad": device_ios_ipad,
	    "device_ios_ipad_retina": device_ios_ipad_retina,
	    "device_ios_iphone5": device_ios_iphone5,
	    "device_ios_iphone6": device_ios_iphone6,
	    "device_ios_iphone6plus": device_ios_iphone6plus,
	    "device_ios_iphone6s": device_ios_iphone6s,
	    "device_ios_iphone6splus": device_ios_iphone6splus,
	    "device_emulator": device_emulator,
	    "device_tablet": device_tablet,
	    "of_challenge_win": of_challenge_win,
	    "of_challenge_lose": of_challenge_lose,
	    "of_challenge_tie": of_challenge_tie, // hi flingo
	    "leaderboard_type_number": leaderboard_type_number,
	    "leaderboard_type_time_mins_secs": leaderboard_type_time_mins_secs,
	    "phy_joint_anchor_1_x": phy_joint_anchor_1_x,
	    "phy_joint_anchor_1_y": phy_joint_anchor_1_y,
	    "phy_joint_anchor_2_x": phy_joint_anchor_2_x,
	    "phy_joint_anchor_2_y": phy_joint_anchor_2_y,
	    "phy_joint_reaction_force_x": phy_joint_reaction_force_x,
	    "phy_joint_reaction_force_y": phy_joint_reaction_force_y,
	    "phy_joint_reaction_torque": phy_joint_reaction_torque,
	    "phy_joint_motor_speed": phy_joint_motor_speed,
	    "phy_joint_angle": phy_joint_angle,
	    "phy_joint_motor_torque": phy_joint_motor_torque,
	    "phy_joint_max_motor_torque": phy_joint_max_motor_torque,
	    "phy_joint_translation": phy_joint_translation,
	    "phy_joint_speed": phy_joint_speed,
	    "phy_joint_motor_force": phy_joint_motor_force,
	    "phy_joint_max_motor_force": phy_joint_max_motor_force,
	    "phy_joint_length_1": phy_joint_length_1,
	    "phy_joint_length_2": phy_joint_length_2,
	    "phy_joint_damping_ratio": phy_joint_damping_ratio,
	    "phy_joint_frequency": phy_joint_frequency,
	    "phy_joint_lower_angle_limit": phy_joint_lower_angle_limit,
	    "phy_joint_upper_angle_limit": phy_joint_upper_angle_limit,
	    "phy_joint_angle_limits": phy_joint_angle_limits,
	    "phy_joint_max_length": phy_joint_max_length,
	    "phy_joint_max_torque": phy_joint_max_torque,
	    "phy_joint_max_force": phy_joint_max_force,
	    "phy_debug_render_shapes": phy_debug_render_shapes,
	    "phy_debug_render_joints": phy_debug_render_joints,
	    "phy_debug_render_coms": phy_debug_render_coms,
	    "phy_debug_render_aabb": phy_debug_render_aabb,
	    "phy_debug_render_obb": phy_debug_render_obb,
	    "phy_debug_render_core_shapes": phy_debug_render_core_shapes,
	    "phy_debug_render_collision_pairs": phy_debug_render_collision_pairs,
	    "phy_particle_flag_water": phy_particle_flag_water,
	    "phy_particle_flag_zombie": phy_particle_flag_zombie,
	    "phy_particle_flag_wall": phy_particle_flag_wall,
	    "phy_particle_flag_spring": phy_particle_flag_spring,
	    "phy_particle_flag_elastic": phy_particle_flag_elastic,
	    "phy_particle_flag_viscous": phy_particle_flag_viscous,
	    "phy_particle_flag_powder": phy_particle_flag_powder,
	    "phy_particle_flag_tensile": phy_particle_flag_tensile,
	    "phy_particle_flag_colourmixing": phy_particle_flag_colourmixing,
	    "phy_particle_flag_colormixing": phy_particle_flag_colormixing,
	    "phy_particle_group_flag_solid": phy_particle_group_flag_solid,
	    "phy_particle_group_flag_rigid": phy_particle_group_flag_rigid,
	    "phy_particle_data_flag_typeflags": phy_particle_data_flag_typeflags,
	    "phy_particle_data_flag_position": phy_particle_data_flag_position,
	    "phy_particle_data_flag_velocity": phy_particle_data_flag_velocity,
	    "phy_particle_data_flag_colour": phy_particle_data_flag_colour,
	    "phy_particle_data_flag_color": phy_particle_data_flag_color,
	    "phy_particle_data_flag_category": phy_particle_data_flag_category,
	    "achievement_our_info": achievement_our_info,
	    "achievement_friends_info": achievement_friends_info,
	    "achievement_leaderboard_info": achievement_leaderboard_info,
	    "achievement_achievement_info": achievement_achievement_info,
	    /*"achievement_filter_all_players": achievement_filter_all_players,
	    "achievement_filter_friends_only": achievement_filter_friends_only,
	    "achievement_filter_favorites_only": achievement_filter_favorites_only,
	    "achievement_filter_friends_alt": achievement_filter_friends_alt,
	    "achievement_filter_favorites_alt": achievement_filter_favorites_alt,
	    "achievement_type_achievement_challenge": achievement_type_achievement_challenge,
	    "achievement_type_score_challenge": achievement_type_score_challenge,*/
	    "achievement_pic_loaded": achievement_pic_loaded,
	    /*"achievement_challenge_completed": achievement_challenge_completed,
	    "achievement_challenge_completed_by_remote": achievement_challenge_completed_by_remote,
	    "achievement_challenge_received": achievement_challenge_received,
	    "achievement_challenge_list_received": achievement_challenge_list_received,
	    "achievement_challenge_launched": achievement_challenge_launched,
	    "achievement_player_info": achievement_player_info,
	    "achievement_purchase_info": achievement_purchase_info,
	    "achievement_msg_result": achievement_msg_result,
	    "achievement_stat_event": achievement_stat_event,*/
	    "achievement_show_ui": achievement_show_ui,
	    "achievement_show_profile": achievement_show_profile,
	    "achievement_show_leaderboard": achievement_show_leaderboard,
	    "achievement_show_achievement": achievement_show_achievement,
	    "achievement_show_bank": achievement_show_bank,
	    "achievement_show_friend_picker": achievement_show_friend_picker,
	    "achievement_show_purchase_prompt": achievement_show_purchase_prompt,
	    "buffer_fixed": buffer_fixed,
	    "buffer_grow": buffer_grow,
	    "buffer_wrap": buffer_wrap,
	    "buffer_fast": buffer_fast,
	    "buffer_vbuffer": buffer_vbuffer,
	    "buffer_u8": buffer_u8,
	    "buffer_s8": buffer_s8,
	    "buffer_u16": buffer_u16,
	    "buffer_s16": buffer_s16,
	    "buffer_u32": buffer_u32,
	    "buffer_s32": buffer_s32,
	    "buffer_f16": buffer_f16,
	    "buffer_f32": buffer_f32,
	    "buffer_f64": buffer_f64,
	    "buffer_bool": buffer_bool,
	    "buffer_string": buffer_string,
	    "buffer_u64": buffer_u64,
	    "buffer_text": buffer_text,
	    "buffer_seek_start": buffer_seek_start,
	    "buffer_seek_relative": buffer_seek_relative,
	    "buffer_seek_end": buffer_seek_end,
	    "buffer_error_general": buffer_error_general,
	    "buffer_error_out_of_space": buffer_error_out_of_space,
	    "buffer_error_invalid_type": buffer_error_invalid_type,
	    "network_socket_tcp": network_socket_tcp,
	    "network_socket_udp": network_socket_udp,
	    "network_socket_bluetooth": network_socket_bluetooth,
	    "network_socket_tcp_psn": network_socket_tcp_psn,
	    "network_socket_udp_psn": network_socket_udp_psn,
	    "network_socket_udp_switch": network_socket_udp_switch,
	    "network_socket_ws": network_socket_ws,
	    "network_socket_wss": network_socket_wss,
	    "network_type_connect": network_type_connect,
	    "network_type_disconnect": network_type_disconnect,
	    "network_type_data": network_type_data,
	    "network_type_non_blocking_connect": network_type_non_blocking_connect,
	    "network_type_up": network_type_up,
	    "network_type_up_failed": network_type_up_failed,
	    "network_type_down": network_type_down,
	    "network_config_connect_timeout": network_config_connect_timeout,
	    "network_config_use_non_blocking_socket": network_config_use_non_blocking_socket,
	    "network_config_enable_reliable_udp": network_config_enable_reliable_udp,
	    "network_config_disable_reliable_udp": network_config_disable_reliable_udp,
	    "network_config_avoid_time_wait": network_config_avoid_time_wait,
	    "network_config_websocket_protocol": network_config_websocket_protocol,
	    "network_config_enable_multicast": network_config_enable_multicast,
	    "network_config_disable_multicast": network_config_disable_multicast,
	    "network_connect_none": network_connect_none,
	    "network_connect_blocking": network_connect_blocking,
	    "network_connect_nonblocking": network_connect_nonblocking,
	    "network_connect_active": network_connect_active,
	    "network_connect_passive": network_connect_passive,
	    "network_send_binary": network_send_binary,
	    "network_send_text": network_send_text,
	    "vertex_usage_position": vertex_usage_position,
	    "vertex_usage_colour": vertex_usage_colour,
	    "vertex_usage_color": vertex_usage_color,
	    "vertex_usage_normal": vertex_usage_normal,
	    "vertex_usage_textcoord": vertex_usage_textcoord,
	    "vertex_usage_texcoord": vertex_usage_texcoord,
	    "vertex_usage_blendweight": vertex_usage_blendweight,
	    "vertex_usage_blendindices": vertex_usage_blendindices,
	    "vertex_usage_psize": vertex_usage_psize,
	    "vertex_usage_tangent": vertex_usage_tangent,
	    "vertex_usage_binormal": vertex_usage_binormal,
	    "vertex_usage_fog": vertex_usage_fog,
	    "vertex_usage_depth": vertex_usage_depth,
	    "vertex_usage_sample": vertex_usage_sample,
	    "vertex_type_float1": vertex_type_float1,
	    "vertex_type_float2": vertex_type_float2,
	    "vertex_type_float3": vertex_type_float3,
	    "vertex_type_float4": vertex_type_float4,
	    "vertex_type_colour": vertex_type_colour,
	    "vertex_type_color": vertex_type_color,
	    "vertex_type_ubyte4": vertex_type_ubyte4,
	    "ds_type_map": ds_type_map,
	    "ds_type_list": ds_type_list,
	    "ds_type_stack": ds_type_stack,
	    "ds_type_queue": ds_type_queue,
	    "ds_type_grid": ds_type_grid,
	    "ds_type_priority": ds_type_priority,
	    "iap_ev_storeload": iap_ev_storeload,
	    "iap_ev_product": iap_ev_product,
	    "iap_ev_purchase": iap_ev_purchase,
	    "iap_ev_consume": iap_ev_consume,
	    "iap_ev_restore": iap_ev_restore,
	    "iap_storeload_ok": iap_storeload_ok,
	    "iap_storeload_failed": iap_storeload_failed,
	    "iap_status_uninitialised": iap_status_uninitialised,
	    "iap_status_unavailable": iap_status_unavailable,
	    "iap_status_loading": iap_status_loading,
	    "iap_status_available": iap_status_available,
	    "iap_status_processing": iap_status_processing,
	    "iap_status_restoring": iap_status_restoring,
	    "iap_failed": iap_failed,
	    "iap_unavailable": iap_unavailable,
	    "iap_available": iap_available,
	    "iap_purchased": iap_purchased,
	    "iap_canceled": iap_canceled,
	    "iap_refunded": iap_refunded,
	    "matrix_view": matrix_view,
	    "matrix_projection": matrix_projection,
	    "matrix_world": matrix_world,
	    "timezone_local": timezone_local,
	    "timezone_utc": timezone_utc,
	    "gamespeed_fps": gamespeed_fps,
	    "gamespeed_microseconds": gamespeed_microseconds,
	    "spritespeed_framespersecond": spritespeed_framespersecond,
	    "spritespeed_framespergameframe": spritespeed_framespergameframe,
	    /*"xboxone_fileerror_noerror": xboxone_fileerror_noerror,
	    "xboxone_fileerror_outofmemory": xboxone_fileerror_outofmemory,
	    "xboxone_fileerror_usernotfound": xboxone_fileerror_usernotfound,
	    "xboxone_fileerror_unknownerror": xboxone_fileerror_unknownerror,
	    "xboxone_fileerror_cantopenfile": xboxone_fileerror_cantopenfile,
	    "xboxone_fileerror_blobnotfound": xboxone_fileerror_blobnotfound,
	    "xboxone_fileerror_containernotinsync": xboxone_fileerror_containernotinsync,
	    "xboxone_fileerror_containersyncfailed": xboxone_fileerror_containersyncfailed,
	    "xboxone_fileerror_invalidcontainername": xboxone_fileerror_invalidcontainername,
	    "xboxone_fileerror_noaccess": xboxone_fileerror_noaccess,
	    "xboxone_fileerror_noxboxliveinfo": xboxone_fileerror_noxboxliveinfo,
	    "xboxone_fileerror_outoflocalstorage": xboxone_fileerror_outoflocalstorage,
	    "xboxone_fileerror_providedbuffertoosmall": xboxone_fileerror_providedbuffertoosmall,
	    "xboxone_fileerror_quotaexceeded": xboxone_fileerror_quotaexceeded,
	    "xboxone_fileerror_updatetoobig": xboxone_fileerror_updatetoobig,
	    "xboxone_fileerror_usercanceled": xboxone_fileerror_usercanceled,
	    "xboxone_gamerpic_small": xboxone_gamerpic_small,
	    "xboxone_gamerpic_medium": xboxone_gamerpic_medium,
	    "xboxone_gamerpic_large": xboxone_gamerpic_large,
	    "xboxone_agegroup_unknown": xboxone_agegroup_unknown,
	    "xboxone_agegroup_child": xboxone_agegroup_child,
	    "xboxone_agegroup_teen": xboxone_agegroup_teen,
	    "xboxone_agegroup_adult": xboxone_agegroup_adult,
	    "xboxone_privilege_internet_browsing": xboxone_privilege_internet_browsing,
	    "xboxone_privilege_social_network_sharing": xboxone_privilege_social_network_sharing,
	    "xboxone_privilege_share_kinect_content": xboxone_privilege_share_kinect_content,
	    "xboxone_privilege_video_communications": xboxone_privilege_video_communications,
	    "xboxone_privilege_communications": xboxone_privilege_communications,
	    "xboxone_privilege_user_created_content": xboxone_privilege_user_created_content,
	    "xboxone_privilege_multiplayer_sessions": xboxone_privilege_multiplayer_sessions,
	    "xboxone_privilege_sessions": xboxone_privilege_sessions,
	    "xboxone_privilege_fitness_upload": xboxone_privilege_fitness_upload,
	    "xboxone_privilege_result_aborted": xboxone_privilege_result_aborted,
	    "xboxone_privilege_result_banned": xboxone_privilege_result_banned,
	    "xboxone_privilege_result_no_issue": xboxone_privilege_result_no_issue,
	    "xboxone_privilege_result_purchase_required": xboxone_privilege_result_purchase_required,
	    "xboxone_privilege_result_restricted": xboxone_privilege_result_restricted,
	    "xboxone_privilege_result_unknown": xboxone_privilege_result_unknown,
	    "xboxone_match_visibility_usetemplate": xboxone_match_visibility_usetemplate,
	    "xboxone_match_visibility_open": xboxone_match_visibility_open,
	    "xboxone_match_visibility_private": xboxone_match_visibility_private,
	    "xboxone_chat_relationship_none": xboxone_chat_relationship_none,
	    "xboxone_chat_relationship_receive_all": xboxone_chat_relationship_receive_all,
	    "xboxone_chat_relationship_receive_audio": xboxone_chat_relationship_receive_audio,
	    "xboxone_chat_relationship_receive_text": xboxone_chat_relationship_receive_text,
	    "xboxone_chat_relationship_send_all": xboxone_chat_relationship_send_all,
	    "xboxone_chat_relationship_send_and_receive_all": xboxone_chat_relationship_send_and_receive_all,
	    "xboxone_chat_relationship_send_microphone_audio": xboxone_chat_relationship_send_microphone_audio,
	    "xboxone_chat_relationship_send_text": xboxone_chat_relationship_send_text,
	    "xboxone_chat_relationship_send_text_to_speech_audio": xboxone_chat_relationship_send_text_to_speech_audio,
	    "xboxone_achievement_already_unlocked": xboxone_achievement_already_unlocked,
	    "xboxone_achievement_already_unlocked": xboxone_achievement_already_unlocked,
	    "xboxone_achievement_progress_unknown": xboxone_achievement_progress_unknown,
	    "xboxone_achievement_progress_unlocked": xboxone_achievement_progress_unlocked,
	    "xboxone_achievement_progress_notstarted": xboxone_achievement_progress_notstarted,
	    "xboxone_achievement_progress_inprogress": xboxone_achievement_progress_inprogress,
	    "e_ms_iap_ProductKind_None": e_ms_iap_ProductKind_None,
	    "e_ms_iap_ProductKind_Consumable": e_ms_iap_ProductKind_Consumable,
	    "e_ms_iap_ProductKind_Durable": e_ms_iap_ProductKind_Durable,
	    "e_ms_iap_ProductKind_Game": e_ms_iap_ProductKind_Game,
	    "e_ms_iap_ProductKind_Pass": e_ms_iap_ProductKind_Pass,
	    "e_ms_iap_ProductKind_UnmanagedConsumable": e_ms_iap_ProductKind_UnmanagedConsumable,
	    "e_ms_iap_PackageKind_Game": e_ms_iap_PackageKind_Game,
	    "e_ms_iap_PackageKind_Content": e_ms_iap_PackageKind_Content,
	    "e_ms_iap_PackageEnumerationScope_ThisOnly": e_ms_iap_PackageEnumerationScope_ThisOnly,
	    "e_ms_iap_PackageEnumerationScope_ThisAndRelated": e_ms_iap_PackageEnumerationScope_ThisAndRelated,
	    "device_gdk_unknown": device_gdk_unknown,
	    "device_gdk_pc": device_gdk_pc,
	    "device_gdk_xboxone": device_gdk_xboxone,
	    "device_gdk_xboxones": device_gdk_xboxones,
	    "device_gdk_xboxonex": device_gdk_xboxonex,
	    "device_gdk_xboxonexdevkit": device_gdk_xboxonexdevkit,
	    "device_gdk_xboxseriess": device_gdk_xboxseriess,
	    "device_gdk_xboxseriesx": device_gdk_xboxseriesx,
	    "device_gdk_xboxseriesdevkit": device_gdk_xboxseriesdevkit,
	    "xboxlive_fileerror_noerror": xboxlive_fileerror_noerror,
	    "xboxlive_fileerror_outofmemory": xboxlive_fileerror_outofmemory,
	    "xboxlive_fileerror_usernotfound": xboxlive_fileerror_usernotfound,
	    "xboxlive_fileerror_unknownerror": xboxlive_fileerror_unknownerror,
	    "xboxlive_fileerror_cantopenfile": xboxlive_fileerror_cantopenfile,
	    "xboxlive_fileerror_blobnotfound": xboxlive_fileerror_blobnotfound,
	    "xboxlive_fileerror_containernotinsync": xboxlive_fileerror_containernotinsync,
	    "xboxlive_fileerror_containersyncfailed": xboxlive_fileerror_containersyncfailed,
	    "xboxlive_fileerror_invalidcontainername": xboxlive_fileerror_invalidcontainername,
	    "xboxlive_fileerror_noaccess": xboxlive_fileerror_noaccess,
	    "xboxlive_fileerror_noxboxliveinfo": xboxlive_fileerror_noxboxliveinfo,
	    "xboxlive_fileerror_outoflocalstorage": xboxlive_fileerror_outoflocalstorage,
	    "xboxlive_fileerror_providedbuffertoosmall": xboxlive_fileerror_providedbuffertoosmall,
	    "xboxlive_fileerror_quotaexceeded": xboxlive_fileerror_quotaexceeded,
	    "xboxlive_fileerror_updatetoobig": xboxlive_fileerror_updatetoobig,
	    "xboxlive_fileerror_usercanceled": xboxlive_fileerror_usercanceled,
	    "xboxlive_gamerpic_small": xboxlive_gamerpic_small,
	    "xboxlive_gamerpic_medium": xboxlive_gamerpic_medium,
	    "xboxlive_gamerpic_large": xboxlive_gamerpic_large,
	    "xboxlive_agegroup_unknown": xboxlive_agegroup_unknown,
	    "xboxlive_agegroup_child": xboxlive_agegroup_child,
	    "xboxlive_agegroup_teen": xboxlive_agegroup_teen,
	    "xboxlive_agegroup_adult": xboxlive_agegroup_adult,
	    "xboxlive_chat_relationship_none": xboxlive_chat_relationship_none,
	    "xboxlive_chat_relationship_receive_all": xboxlive_chat_relationship_receive_all,
	    "xboxlive_chat_relationship_receive_audio": xboxlive_chat_relationship_receive_audio,
	    "xboxlive_chat_relationship_receive_text": xboxlive_chat_relationship_receive_text,
	    "xboxlive_chat_relationship_send_all": xboxlive_chat_relationship_send_all,
	    "xboxlive_chat_relationship_send_and_receive_all": xboxlive_chat_relationship_send_and_receive_all,
	    "xboxlive_chat_relationship_send_microphone_audio": xboxlive_chat_relationship_send_microphone_audio,
	    "xboxlive_chat_relationship_send_text": xboxlive_chat_relationship_send_text,
	    "xboxlive_chat_relationship_send_text_to_speech_audio": xboxlive_chat_relationship_send_text_to_speech_audio,
	    "uwp_privilege_internet_browsing": uwp_privilege_internet_browsing,
	    "uwp_privilege_social_network_sharing": uwp_privilege_social_network_sharing,
	    "uwp_privilege_share_kinect_content": uwp_privilege_share_kinect_content,
	    "uwp_privilege_video_communications": uwp_privilege_video_communications,
	    "uwp_privilege_communications": uwp_privilege_communications,
	    "uwp_privilege_user_created_content": uwp_privilege_user_created_content,
	    "uwp_privilege_multiplayer_sessions": uwp_privilege_multiplayer_sessions,
	    "uwp_privilege_sessions": uwp_privilege_sessions,
	    "uwp_privilege_fitness_upload": uwp_privilege_fitness_upload,
	    "uwp_privilege_result_aborted": uwp_privilege_result_aborted,
	    "uwp_privilege_result_banned": uwp_privilege_result_banned,
	    "uwp_privilege_result_no_issue": uwp_privilege_result_no_issue,
	    "uwp_privilege_result_purchase_required": uwp_privilege_result_purchase_required,
	    "uwp_privilege_result_restricted": uwp_privilege_result_restricted,
	    "xboxlive_match_visibility_usetemplate": xboxlive_match_visibility_usetemplate,
	    "xboxlive_match_visibility_open": xboxlive_match_visibility_open,
	    "xboxlive_match_visibility_private": xboxlive_match_visibility_private,
	    "xboxlive_achievement_already_unlocked": xboxlive_achievement_already_unlocked,
	    "xboxlive_achievement_progress_unknown": xboxlive_achievement_progress_unknown,
	    "xboxlive_achievement_progress_unlocked": xboxlive_achievement_progress_unlocked,
	    "xboxlive_achievement_progress_notstarted": xboxlive_achievement_progress_notstarted,
	    "xboxlive_achievement_progress_inprogress": xboxlive_achievement_progress_inprogress,
	    "PSN_LEADERBOARD_SCORE_MSG": PSN_LEADERBOARD_SCORE_MSG,
	    "PSN_LEADERBOARD_SCORE_RANGE_MSG": PSN_LEADERBOARD_SCORE_RANGE_MSG,
	    "PSN_LEADERBOARD_FRIENDS_SCORES_MSG": PSN_LEADERBOARD_FRIENDS_SCORES_MSG,
	    "PSN_LEADERBOARD_SCORE_POSTED_MSG": PSN_LEADERBOARD_SCORE_POSTED_MSG,
	    "PSN_WEBAPI_MSG": PSN_WEBAPI_MSG,
	    "PSN_TROPHY_INFO_MSG": PSN_TROPHY_INFO_MSG,
	    "PSN_TROPHY_UNLOCKED_MSG": PSN_TROPHY_UNLOCKED_MSG,
	    "PSN_TROPHY_UNLOCK_STATE": PSN_TROPHY_UNLOCK_STATE,
	    "PSN_TROPHY_UNLOCK_CALLBACK": PSN_TROPHY_UNLOCK_CALLBACK,
	    "MATCHMAKING_CONNECTION": MATCHMAKING_CONNECTION,
	    "MATCHMAKING_SESSION": MATCHMAKING_SESSION,
	    "MATCHMAKING_INVITATION": MATCHMAKING_INVITATION,
	    "MATCHMAKING_PLAY_TOGETHER": MATCHMAKING_PLAY_TOGETHER,
	    "PSN_SERVICE_STATE": PSN_SERVICE_STATE,
	    "MATCHMAKING_OPERATOR_EQUAL": MATCHMAKING_OPERATOR_EQUAL,
	    "MATCHMAKING_OPERATOR_NOTEQUAL": MATCHMAKING_OPERATOR_NOTEQUAL,
	    "MATCHMAKING_OPERATOR_LESSTHAN": MATCHMAKING_OPERATOR_LESSTHAN,
	    "MATCHMAKING_OPERATOR_LESSTHANOREQUAL": MATCHMAKING_OPERATOR_LESSTHANOREQUAL,
	    "MATCHMAKING_OPERATOR_GREATERTHAN": MATCHMAKING_OPERATOR_GREATERTHAN,
	    "MATCHMAKING_OPERATOR_GREATERTHANOREQUAL": MATCHMAKING_OPERATOR_GREATERTHANOREQUAL,
	    "switch_controller_joycon_holdtype_vertical": switch_controller_joycon_holdtype_vertical,
	    "switch_controller_joycon_holdtype_horizontal": switch_controller_joycon_holdtype_horizontal,
	    "switch_controller_handheld": switch_controller_handheld,
	    "switch_controller_pro_controller": switch_controller_pro_controller,
	    "switch_controller_joycon_dual": switch_controller_joycon_dual,
	    "switch_controller_joycon_left": switch_controller_joycon_left,
	    "switch_controller_joycon_right": switch_controller_joycon_right,
	    "switch_controller_joycon_assignment_dual": switch_controller_joycon_assignment_dual,
	    "switch_controller_joycon_assignment_single": switch_controller_joycon_assignment_single,
	    "switch_controller_motor_single": switch_controller_motor_single,
	    "switch_controller_motor_left": switch_controller_motor_left,
	    "switch_controller_motor_right": switch_controller_motor_right,
	    "switch_theme_default": switch_theme_default,
	    "switch_theme_user": switch_theme_user,
	    "switch_theme_white": switch_theme_white,
	    "switch_theme_black": switch_theme_black,
	    "switch_screenshot_rotation_none": switch_screenshot_rotation_none,
	    "switch_screenshot_rotation_90": switch_screenshot_rotation_90,
	    "switch_screenshot_rotation_180": switch_screenshot_rotation_180,
	    "switch_screenshot_rotation_270": switch_screenshot_rotation_270,
	    "switch_controller_axis_x": switch_controller_axis_x,
	    "switch_controller_axis_y": switch_controller_axis_y,
	    "switch_controller_axis_z": switch_controller_axis_z,
	    "switch_irsensor_light_target_all": switch_irsensor_light_target_all,
	    "switch_irsensor_light_target_far": switch_irsensor_light_target_far,
	    "switch_irsensor_light_target_near": switch_irsensor_light_target_near,
	    "switch_irsensor_light_target_none": switch_irsensor_light_target_none,
	    "switch_irsensor_ambient_noise_low": switch_irsensor_ambient_noise_low,
	    "switch_irsensor_ambient_noise_middle": switch_irsensor_ambient_noise_middle,
	    "switch_irsensor_ambient_noise_high": switch_irsensor_ambient_noise_high,
	    "switch_irsensor_ambient_noise_unknown": switch_irsensor_ambient_noise_unknown,
	    "switch_irsensor_mode_none": switch_irsensor_mode_none,
	    "switch_irsensor_mode_moment": switch_irsensor_mode_moment,
	    "switch_irsensor_mode_cluster": switch_irsensor_mode_cluster,
	    "switch_irsensor_mode_image": switch_irsensor_mode_image,
	    "switch_irsensor_mode_hand": switch_irsensor_mode_hand,
	    "switch_irsensor_moment_preprocess_binarize": switch_irsensor_moment_preprocess_binarize,
	    "switch_irsensor_moment_preprocess_cutoff": switch_irsensor_moment_preprocess_cutoff,
	    "switch_irsensor_hand_mode_none": switch_irsensor_hand_mode_none,
	    "switch_irsensor_hand_mode_silhouette": switch_irsensor_hand_mode_silhouette,
	    "switch_irsensor_hand_mode_image": switch_irsensor_hand_mode_image,
	    "switch_irsensor_hand_mode_silhouette_and_image": switch_irsensor_hand_mode_silhouette_and_image,
	    "switch_irsensor_hand_mode_silhouette_only": switch_irsensor_hand_mode_silhouette_only,
	    "switch_irsensor_image_format_qvga": switch_irsensor_image_format_qvga,
	    "switch_irsensor_image_format_qqvga": switch_irsensor_image_format_qqvga,
	    "switch_irsensor_image_format_qqqvga": switch_irsensor_image_format_qqqvga,
	    "switch_irsensor_image_format_320x240": switch_irsensor_image_format_320x240,
	    "switch_irsensor_image_format_160x120": switch_irsensor_image_format_160x120,
	    "switch_irsensor_image_format_80x60": switch_irsensor_image_format_80x60,
	    "switch_irsensor_image_format_40x30": switch_irsensor_image_format_40x30,
	    "switch_irsensor_image_format_20x15": switch_irsensor_image_format_20x15,
	    "switch_irsensor_hand_chirality_left": switch_irsensor_hand_chirality_left,
	    "switch_irsensor_hand_chirality_right": switch_irsensor_hand_chirality_right,
	    "switch_irsensor_hand_chirality_unknown": switch_irsensor_hand_chirality_unknown,
	    "switch_irsensor_hand_finger_thumb": switch_irsensor_hand_finger_thumb,
	    "switch_irsensor_hand_finger_index": switch_irsensor_hand_finger_index,
	    "switch_irsensor_hand_finger_middle": switch_irsensor_hand_finger_middle,
	    "switch_irsensor_hand_finger_ring": switch_irsensor_hand_finger_ring,
	    "switch_irsensor_hand_finger_little": switch_irsensor_hand_finger_little,
	    "switch_irsensor_hand_finger_count": switch_irsensor_hand_finger_count,
	    "switch_irsensor_hand_touching_index_middle": switch_irsensor_hand_touching_index_middle,
	    "switch_irsensor_hand_touching_middle_ring": switch_irsensor_hand_touching_middle_ring,
	    "switch_irsensor_hand_touching_ring_little": switch_irsensor_hand_touching_ring_little,
	    "switch_irsensor_hand_touching_count": switch_irsensor_hand_touching_count,
	    "switch_controller_handheld_activation_dual": switch_controller_handheld_activation_dual,
	    "switch_controller_handheld_activation_single": switch_controller_handheld_activation_single,
	    "switch_controller_handheld_activation_none": switch_controller_handheld_activation_none,
	    "switch_cpu_boost_mode_normal": switch_cpu_boost_mode_normal,
	    "switch_cpu_boost_mode_fastload": switch_cpu_boost_mode_fastload,
	    "switch_controller_gyro_zero_drift_loose": switch_controller_gyro_zero_drift_loose,
	    "switch_controller_gyro_zero_drift_standard": switch_controller_gyro_zero_drift_standard,
	    "switch_controller_gyro_zero_drift_tight": switch_controller_gyro_zero_drift_tight,
	    "switch_performance_mode_invalid": switch_performance_mode_invalid,
	    "switch_performance_mode_normal": switch_performance_mode_normal,
	    "switch_performance_mode_boost": switch_performance_mode_boost,
	    "switch_performance_config_invalid": switch_performance_config_invalid,
	    "switch_performance_config_Cpu1020MhzGpu768MhzEmc1600Mhz": switch_performance_config_Cpu1020MhzGpu768MhzEmc1600Mhz,
	    "switch_performance_config_Cpu1020MhzGpu307MhzEmc1331Mhz": switch_performance_config_Cpu1020MhzGpu307MhzEmc1331Mhz,
	    "switch_performance_config_Cpu1020MhzGpu384MhzEmc1331Mhz": switch_performance_config_Cpu1020MhzGpu384MhzEmc1331Mhz,
	    "switch_matchmaking_type_anybody": switch_matchmaking_type_anybody,
	    "switch_matchmaking_type_friends": switch_matchmaking_type_friends,
	    "switch_leaderboard_type_user": switch_leaderboard_type_user,
	    "switch_leaderboard_type_near": switch_leaderboard_type_near,
	    "switch_leaderboard_type_anybody": switch_leaderboard_type_anybody,
	    "switch_leaderboard_type_friends": switch_leaderboard_type_friends,
	    "SWITCH_LEADERBOARD_SCORE_RANGE_MSG": SWITCH_LEADERBOARD_SCORE_RANGE_MSG,
	    "SWITCH_LEADERBOARD_SCORE_POSTED_MSG": SWITCH_LEADERBOARD_SCORE_POSTED_MSG,
	    "SWITCH_LEADERBOARD_COMMON_DATA_POSTED_MSG": SWITCH_LEADERBOARD_COMMON_DATA_POSTED_MSG,
	    "switch_language_japanese": switch_language_japanese,
	    "switch_language_americanenglish": switch_language_americanenglish,
	    "switch_language_french": switch_language_french,
	    "switch_language_german": switch_language_german,
	    "switch_language_italian": switch_language_italian,
	    "switch_language_spanish": switch_language_spanish,
	    "switch_language_chinese": switch_language_chinese,
	    "switch_language_korean": switch_language_korean,
	    "switch_language_dutch": switch_language_dutch,
	    "switch_language_portuguese": switch_language_portuguese,
	    "switch_language_russian": switch_language_russian,
	    "switch_language_taiwanese": switch_language_taiwanese,
	    "switch_language_britishenglish": switch_language_britishenglish,
	    "switch_language_canadianfrench": switch_language_canadianfrench,
	    "switch_language_latinamericanspanish": switch_language_latinamericanspanish,
	    "switch_language_simplifiedchinese": switch_language_simplifiedchinese,
	    "switch_language_traditionalchinese": switch_language_traditionalchinese,
	    "SWITCH_GAMESERVER": SWITCH_GAMESERVER,*/
	    "path_action_stop": path_action_stop,
	    "path_action_restart": path_action_restart,
	    "path_action_continue": path_action_continue,
	    "path_action_reverse": path_action_reverse,
	    /*"vbm_fast": vbm_fast,
	    "vbm_compatible": vbm_compatible,
	    "vbm_most_compatible": vbm_most_compatible,*/
	    "tm_sleep": tm_sleep,
	    "tm_countvsyncs": tm_countvsyncs,
	    "tm_systemtiming": tm_systemtiming,
	    "layerelementtype_undefined": layerelementtype_undefined,
	    "layerelementtype_background": layerelementtype_background,
	    "layerelementtype_instance": layerelementtype_instance,
	    "layerelementtype_oldtilemap": layerelementtype_oldtilemap,
	    "layerelementtype_sprite": layerelementtype_sprite,
	    "layerelementtype_tilemap": layerelementtype_tilemap,
	    "layerelementtype_particlesystem": layerelementtype_particlesystem,
	    "layerelementtype_tile": layerelementtype_tile,
	    "layerelementtype_sequence": layerelementtype_sequence,
	    "layerelementtype_text": layerelementtype_text,
	    "tile_rotate": tile_rotate,
	    "tile_flip": tile_flip,
	    "tile_mirror": tile_mirror,
	    "tile_index_mask": tile_index_mask,
	    "textalign_left": textalign_left,
	    "textalign_center": textalign_center,
	    "textalign_right": textalign_right,
	    "textalign_justify": textalign_justify,
	    "textalign_top": textalign_top,
	    "textalign_middle": textalign_middle,
	    "textalign_bottom": textalign_bottom,
	    "seqplay_oneshot": seqplay_oneshot,
	    "seqplay_loop": seqplay_loop,
	    "seqplay_pingpong": seqplay_pingpong,
	    "seqdir_right": seqdir_right,
	    "seqdir_left": seqdir_left,
	    "seqtracktype_graphic": seqtracktype_graphic,
	    "seqtracktype_audio": seqtracktype_audio,
	    "seqtracktype_real": seqtracktype_real,
	    "seqtracktype_color": seqtracktype_color,
	    "seqtracktype_colour": seqtracktype_colour,
	    "seqtracktype_bool": seqtracktype_bool,
	    "seqtracktype_string": seqtracktype_string,
	    "seqtracktype_sequence": seqtracktype_sequence,
	    "seqtracktype_clipmask": seqtracktype_clipmask,
	    "seqtracktype_clipmask_mask": seqtracktype_clipmask_mask,
	    "seqtracktype_clipmask_subject": seqtracktype_clipmask_subject,
	    "seqtracktype_group": seqtracktype_group,
	    "seqtracktype_empty": seqtracktype_empty,
	    "seqtracktype_spriteframes": seqtracktype_spriteframes,
	    "seqtracktype_instance": seqtracktype_instance,
	    "seqtracktype_message": seqtracktype_message,
	    "seqtracktype_moment": seqtracktype_moment,
	    "seqtracktype_text": seqtracktype_text,
	    "seqtracktype_particlesystem": seqtracktype_particlesystem,
	    "seqtracktype_audioeffect": seqtracktype_audioeffect,
	    "animcurvetype_linear": animcurvetype_linear,
	    "animcurvetype_catmullrom": animcurvetype_catmullrom,
	    "animcurvetype_bezier": animcurvetype_bezier,
	    "seqaudiokey_loop": seqaudiokey_loop,
	    "seqaudiokey_oneshot": seqaudiokey_oneshot,
	    "seqtextkey_left": seqtextkey_left,
	    "seqtextkey_center": seqtextkey_center,
	    "seqtextkey_right": seqtextkey_right,
	    "seqtextkey_justify": seqtextkey_justify,
	    "seqtextkey_top": seqtextkey_top,
	    "seqtextkey_middle": seqtextkey_middle,
	    "seqtextkey_bottom": seqtextkey_bottom,
	    "seqinterpolation_assign": seqinterpolation_assign,
	    "seqinterpolation_lerp": seqinterpolation_lerp,
	    "cmpfunc_never": cmpfunc_never,
	    "cmpfunc_less": cmpfunc_less,
	    "cmpfunc_equal": cmpfunc_equal,
	    "cmpfunc_lessequal": cmpfunc_lessequal,
	    "cmpfunc_greater": cmpfunc_greater,
	    "cmpfunc_notequal": cmpfunc_notequal,
	    "cmpfunc_greaterequal": cmpfunc_greaterequal,
	    "cmpfunc_always": cmpfunc_always,
	    "stencilop_keep": stencilop_keep,
	    "stencilop_zero": stencilop_zero,
	    "stencilop_replace": stencilop_replace,
	    "stencilop_incr_wrap": stencilop_incr_wrap,
	    "stencilop_decr_wrap": stencilop_decr_wrap,
	    "stencilop_invert": stencilop_invert,
	    "stencilop_incr": stencilop_incr,
	    "stencilop_decr": stencilop_decr,
	    "cull_noculling": cull_noculling,
	    "cull_clockwise": cull_clockwise,
	    "cull_counterclockwise": cull_counterclockwise,
	    "lighttype_dir": lighttype_dir,
	    "lighttype_point": lighttype_point,
	    "bboxmode_automatic": bboxmode_automatic,
	    "bboxmode_fullimage": bboxmode_fullimage,
	    "bboxmode_manual": bboxmode_manual,
	    "bboxkind_precise": bboxkind_precise,
	    "bboxkind_rectangular": bboxkind_rectangular,
	    "bboxkind_ellipse": bboxkind_ellipse,
	    "bboxkind_diamond": bboxkind_diamond,
	    "bboxkind_spine": bboxkind_spine,
	    "kbv_type_default": kbv_type_default,
	    "kbv_type_ascii": kbv_type_ascii,
	    "kbv_type_url": kbv_type_url,
	    "kbv_type_email": kbv_type_email,
	    "kbv_type_numbers": kbv_type_numbers,
	    "kbv_type_phone": kbv_type_phone,
	    "kbv_type_phone_name": kbv_type_phone_name,
	    "kbv_returnkey_default": kbv_returnkey_default,
	    "kbv_returnkey_go": kbv_returnkey_go,
	    "kbv_returnkey_google": kbv_returnkey_google,
	    "kbv_returnkey_join": kbv_returnkey_join,
	    "kbv_returnkey_next": kbv_returnkey_next,
	    "kbv_returnkey_route": kbv_returnkey_route,
	    "kbv_returnkey_search": kbv_returnkey_search,
	    "kbv_returnkey_send": kbv_returnkey_send,
	    "kbv_returnkey_yahoo": kbv_returnkey_yahoo,
	    "kbv_returnkey_done": kbv_returnkey_done,
	    "kbv_returnkey_continue": kbv_returnkey_continue,
	    "kbv_returnkey_emergency": kbv_returnkey_emergency,
	    "kbv_autocapitalize_none": kbv_autocapitalize_none,
	    "kbv_autocapitalize_words": kbv_autocapitalize_words,
	    "kbv_autocapitalize_sentences": kbv_autocapitalize_sentences,
	    "kbv_autocapitalize_characters": kbv_autocapitalize_characters,
	    "os_permission_denied_dont_request": os_permission_denied_dont_request,
	    "os_permission_denied": os_permission_denied,
	    "os_permission_granted": os_permission_granted,
	    "nineslice_left": nineslice_left,
	    "nineslice_top": nineslice_top,
	    "nineslice_right": nineslice_right,
	    "nineslice_bottom": nineslice_bottom,
	    "nineslice_centre": nineslice_centre,
	    "nineslice_center": nineslice_center,
	    "nineslice_stretch": nineslice_stretch,
	    "nineslice_repeat": nineslice_repeat,
	    "nineslice_mirror": nineslice_mirror,
	    "nineslice_blank": nineslice_blank,
	    "nineslice_hide": nineslice_hide,
	    "texturegroup_status_unloaded": texturegroup_status_unloaded,
	    "texturegroup_status_loading": texturegroup_status_loading,
	    "texturegroup_status_loaded": texturegroup_status_loaded,
	    "texturegroup_status_fetched": texturegroup_status_fetched,
	    "surface_rgba8unorm": surface_rgba8unorm,
	    "surface_r16float": surface_r16float,
	    "surface_r32float": surface_r32float,
	    "surface_rgba4unorm": surface_rgba4unorm,
	    "surface_r8unorm": surface_r8unorm,
	    "surface_rg8unorm": surface_rg8unorm,
	    "surface_rgba16float": surface_rgba16float,
	    "surface_rgba32float": surface_rgba32float,
	    "os_type": os_type,
	    "os_browser": os_browser,
	    "rollback_connected_to_peer": rollback_connected_to_peer,
	    "rollback_synchronizing_with_peer": rollback_synchronizing_with_peer,
	    "rollback_synchronized_with_peer": rollback_synchronized_with_peer,
	    "rollback_disconnected_from_peer": rollback_disconnected_from_peer,
	    "rollback_game_interrupted": rollback_game_interrupted,
	    "rollback_game_resumed": rollback_game_resumed,
	    "rollback_game_full": rollback_game_full,
	    "rollback_game_info": rollback_game_info,
	    "rollback_connection_rejected": rollback_connection_rejected,
	    "rollback_protocol_rejected": rollback_protocol_rejected,
	    "rollback_end_game": rollback_end_game,
	    "rollback_chat_message": rollback_chat_message,
	    "rollback_player_prefs": rollback_player_prefs,
	    "rollback_high_latency": rollback_high_latency,
	    "rollback_connect_info": rollback_connect_info,
	    "rollback_connect_error": rollback_connect_error,
        "GM_build_date": GM_build_date,
        "GM_version": GM_version,
        "GM_runtime_version": GM_runtime_version,
        "GM_built_type": GM_build_type,
	}
}
#endregion

#region overrides & builtins
function __gml_has_signature(_scope)
{
	return is_struct(_scope) && struct_exists(_scope, __gml_Method_Signature)
}

// preparations
function __gml_method_get_self_real(fn)
{
	static _method_get_self = asset_get_index("method_get_self");
	return _method_get_self(fn);
}

function __gml_method_real(a, b)
{
    static _method = asset_get_index("method");
    return _method(a, b);
}

function __gml_static_get_real(a)
{
    static _static_get = asset_get_index("static_get");
    return _static_get(a);
}

// method
#macro method __gml_method
function __gml_method(new_self, fn)
{
    var this_self = __gml_method_get_self_real(fn);
    if __gml_has_signature(this_self)
    {
        var _copy = {};
        gml_util_struct_copy(this_self, _copy);
        _copy.current_env = new_self;
        return __gml_method_real(_copy, this_self.is_constructor ? __gml_vm_constructor : __gml_vm_function);
    }

    return __gml_method_real(new_self, fn);
}


// method_get_self
#macro method_get_self __gml_method_get_self
function __gml_method_get_self(fn)
{
	var this_self = __gml_method_get_self_real(fn);
	
	if __gml_has_signature(this_self)
		return this_self.current_env;
		
	return this_self;
}

#macro static_get __gml_static_get
function __gml_static_get(fn)
{
	var this_self = __gml_method_get_self_real(fn);
	
	if __gml_has_signature(this_self)
	{
		var programdata = this_self.compiled_program.GetData(this_self.origin_script);
		return programdata.vm_statics.struct;
	}
	
	return __gml_static_get_real(fn)
}

// builtins
function __gml_get_builtin(_builtin)
{
	if (_builtin == "method")
		return __gml_method;
	if (_builtin == "method_get_self")
		return __gml_method_get_self;
	if (_builtin == "static_get")
		return __gml_static_get;
	
	var _asset = asset_get_index(_builtin)
	return _asset;
}
#endregion

#region vm
function gmlVM(compiled_program, self_env = undefined, other_env = undefined) constructor
{
    self.compiled_program = compiled_program
    self.starting_self_env = self_env;
    self.starting_other_env = other_env;
    
    self.argcount = 0;
    self.argument_local_ids = []; // the ID for arguments' local variable slot, where the index is the arg number
    
    static PushEnv = function (env)
	{
	    array_push(self.env_stack, self.cur_env);
	    self.env_stack_size++;
	
	    self.other_env = self.cur_env;
	    self.cur_env = env;
	}
	
	static PopEnv = function ()
	{
	    var popped_env = self.cur_env;
	    var prev_env = array_pop(self.env_stack);
	
	    self.env_stack_size--;
	
	    self.cur_env = prev_env;
	    self.other_env = self.env_stack_size == 0 ? global : self.env_stack[self.env_stack_size - 1];
	
	    return popped_env;
	}
    
    self.__loaded_instrs = []
    self.__local_nameslookup = []
    self.__local_statics_ref = undefined
    self.__local_statics_attendance_ref = undefined
    self.__debug_hints = undefined
    
    static Return = function (value = undefined)
    {
    	self.has_returned = true;
    	self.return_value = value;
    }
    
    self.stack = -1;
    self.trycatch_stack = ds_stack_create();
    
    static PushTryCatch = function (catch_location)
    {
    	ds_stack_push(self.trycatch_stack, {
    		catch_location, 
    		stack_depth: ds_stack_size(self.stack), 
    		env_depth: self.env_stack_size,
    	})
    }
    
    static PopTryCatch = function ()
    {
    	return ds_stack_pop(self.trycatch_stack)
    }
    static ActivateTryCatch = function (err)
	{
	    var _state = self.PopTryCatch();
	    // pop away ONLY the items pushed inside the try block
	    repeat (ds_stack_size(self.stack) - _state.stack_depth)
	        ds_stack_pop(self.stack);
	    repeat (self.env_stack_size - _state.env_depth)
	        self.PopEnv();
	    // push the caught exception so catch(e) can hold it
	    ds_stack_push(self.stack, err);
	    self.pc = _state.catch_location - 1;
	}
    
    static __Initialize = function ()
    {
    	self.stack = ds_stack_create()
    
	    self.pc = -1
	    
	    self.locals = undefined
	    
	    self.env_stack = []
	    self.env_stack_size = 0
	    
	    self.cur_env = global
	    self.other_env = global
    }
    
    static __Load = function (target_script)
    {
    	self.has_returned = false;
    	self.return_value = false;
    	
    	var program_data = self.compiled_program.GetData(target_script)
    	var locals_len = program_data.locals_len;
    	var localnames = program_data.localnames;
    	var staticdata = program_data.vm_statics;
    	var statics = staticdata.struct;
    	var statics_attendance = staticdata.attendance;
    	
        self.__loaded_instrs = program_data.code;
        self.__local_nameslookup = localnames; // annoying nametable
        self.__local_statics_ref = statics;
        self.__local_statics_attendance_ref = statics_attendance;
        self.__debug_hints = program_data.debug_hints;
        
        self.target_script = target_script;
        
        self.__Initialize();
        
        // OKAY SO THIS LOCALS ARRAY DOUBLES AS AN ARGUMENT ARRAY SINCE
        // IT ALSO CONTAINS ARGUMENTS THANKS TO THE LOCALS' ID OPTIMIZATION
        // AND IF THE ARGUMENT ORDER EVER GETS MESSED UP THE ARGUMENTS ARRAY ASSUMPTION ALSO DOES
        self.locals = array_create(locals_len, undefined)
        
        self.PushEnv(self.starting_other_env ?? {})
        self.PushEnv(self.starting_self_env ?? {})
    }
    
    static __GetDebugHint = function ()
    {
    	var i = self.pc;
    	while i >= array_length(self.__debug_hints) || !is_struct(self.__debug_hints[i])
    		i--
    		
    	return self.__debug_hints[i]
    }
    
    static __ErrorHandler = function (_err)
    {
    	var _hint = self.__GetDebugHint();
    	var _message = is_struct(_err) ? _err.message : _err;
    	var _new_msg = $"gml.gml runtime error @ line {_hint.line} column {_hint.column}: {_message}";
    	show_error(_new_msg, true);
    }
    
    static __Execute = function ()
    {
    	var instrs = self.__loaded_instrs;
        var len = array_length(instrs), max_pc = len - 1;
        while (self.pc < max_pc)
        {
            try
            {
            	var instr = instrs[++self.pc];
	            var ret = instr[0](self, instr);
	            if (self.has_returned)
	            	return self.return_value;
            }
            catch (_err)
            {
            	trace($"gml.gml runtime caught exception: {_err}")
            	// attempt to handle, if not, bail
            	if !ds_stack_empty(self.trycatch_stack)
            		self.ActivateTryCatch(_err);
            	else
            		self.__ErrorHandler(_err);
            }
        }
    }
    
    static Run = function ()
    {
    	// init globals real quick, make them exist
    	var _global_names = self.compiled_program.globals_names;
	    for (var i = 0; i < array_length(_global_names); i++)
	    {
	    	var _globalname = _global_names[i]
	    	if !variable_global_exists(_globalname)
	    	{
	    		variable_global_set(_globalname, undefined)
	    	}
	    }
    	self.__Load("$")
    	return self.__Execute()
    }
    
    static Dispose = function ()
    {
    	if ds_exists(self.stack, ds_type_stack)
    		ds_stack_destroy(self.stack)
    	if ds_exists(self.trycatch_stack, ds_type_stack)
    		ds_stack_destroy(self.trycatch_stack)
    }
}

// special values on the stack
function __gml_vm_WithIterator(target) constructor
{
	self.target = target
	self.current_env = noone;
	self.workload = []
	self.workload_len = 0;
	self.ptr = 0;
	self.has_pushed = false;
	
	// using with to make with
	with self.target
	{
		array_push(other.workload, self)
		other.workload_len++;
	}
	
	static Step = function (vm)
	{
		if (self.has_pushed)
			vm.PopEnv();
			
		if self.ptr >= self.workload_len
			return false;
		
		self.has_pushed = true;
		vm.PushEnv(self.workload[self.ptr++]);
		
		return true;
	}
}

#region DEBUG
function __gml_Crash_if_Undef(vm, d)
{
	if is_undefined(d)
	{
	    trace($"CRASH in script '{vm.target_script}' at pc={vm.pc}, locals={vm.locals}, localnames={vm.__local_nameslookup}");
	    vm.compiled_program.DebugData(vm.target_script);
	    
	    if is_struct(vm.cur_env)
	    {
		    trace("cur_env keys: ", struct_get_names(vm.cur_env));
		    trace("cur_env static: ", __gml_static_get_real(vm.cur_env));
	    }
	    else
	    	trace("cur_env keys and statics unavailable due to invalid env")
	}
}
#endregion

// core control flow (assumes for-loop does pc++ after each instruction)
function __gml_op_jump(vm, inst)         { vm.pc = inst[1] - 1; }
function __gml_op_branch_true(vm, inst)  { if (ds_stack_pop(vm.stack))  vm.pc = inst[1] - 1; }
function __gml_op_branch_false(vm, inst) { if (!ds_stack_pop(vm.stack)) vm.pc = inst[1] - 1; }

// arithmetic (Note: gmlOpNode compiles rhs first, lhs second, so top of stack is lhs!)
function __gml_op_add(vm, inst)
{
    var a = ds_stack_pop(vm.stack), b = ds_stack_pop(vm.stack);
    ds_stack_push(vm.stack, a + b);
}
function __gml_op_addconst(vm, inst)
{
    ds_stack_push(vm.stack, ds_stack_pop(vm.stack) + inst[1]);
}
function __gml_op_subtract(vm, inst)
{
    var a = ds_stack_pop(vm.stack), b = ds_stack_pop(vm.stack);
    ds_stack_push(vm.stack, a - b);
}
function __gml_op_multiply(vm, inst)
{
    var a = ds_stack_pop(vm.stack), b = ds_stack_pop(vm.stack);
    ds_stack_push(vm.stack, a * b);
}
function __gml_op_divide(vm, inst)
{
    var a = ds_stack_pop(vm.stack), b = ds_stack_pop(vm.stack);
    ds_stack_push(vm.stack, a / b);
}
function __gml_op_modulus(vm, inst)
{
    var a = ds_stack_pop(vm.stack), b = ds_stack_pop(vm.stack);
    ds_stack_push(vm.stack, a % b);
}
function __gml_op_nullish(vm, inst)
{
    var a = ds_stack_pop(vm.stack), b = ds_stack_pop(vm.stack);
    ds_stack_push(vm.stack, a ?? b);
}

// boolean
function __gml_op_negate(vm, inst)
{
    ds_stack_push(vm.stack, !ds_stack_pop(vm.stack));
}
function __gml_op_bool_or(vm, inst)
{
    var a = ds_stack_pop(vm.stack), b = ds_stack_pop(vm.stack);
    ds_stack_push(vm.stack, a || b);
}
function __gml_op_bool_and(vm, inst)
{
    var a = ds_stack_pop(vm.stack), b = ds_stack_pop(vm.stack);
    ds_stack_push(vm.stack, a && b);
}
function __gml_op_bool_equal(vm, inst)
{
    var a = ds_stack_pop(vm.stack), b = ds_stack_pop(vm.stack);
    ds_stack_push(vm.stack, a == b);
}
function __gml_op_bool_softequal(vm, inst)
{
	// optimized one off instruction to help us not repush the original element in switch statements
	var a = ds_stack_pop(vm.stack), b = ds_stack_top(vm.stack);
	ds_stack_push(vm.stack, a == b)
}
function __gml_op_bool_nequal(vm, inst)
{
    var a = ds_stack_pop(vm.stack), b = ds_stack_pop(vm.stack);
    ds_stack_push(vm.stack, a != b);
}
function __gml_op_bool_lt(vm, inst)
{
    var a = ds_stack_pop(vm.stack), b = ds_stack_pop(vm.stack);
    ds_stack_push(vm.stack, a < b);
}
function __gml_op_bool_bt(vm, inst)
{
    var a = ds_stack_pop(vm.stack), b = ds_stack_pop(vm.stack);
    ds_stack_push(vm.stack, a > b);
}
function __gml_op_bool_lt_eq(vm, inst)
{
    var a = ds_stack_pop(vm.stack), b = ds_stack_pop(vm.stack);
    ds_stack_push(vm.stack, a <= b);
}
function __gml_op_bool_bt_eq(vm, inst)
{
    var a = ds_stack_pop(vm.stack), b = ds_stack_pop(vm.stack);
    ds_stack_push(vm.stack, a >= b);
}

// binary
function __gml_op_bit_or(vm, inst)
{
    var a = ds_stack_pop(vm.stack), b = ds_stack_pop(vm.stack);
    ds_stack_push(vm.stack, a | b);
}
function __gml_op_bit_and(vm, inst)
{
    var a = ds_stack_pop(vm.stack), b = ds_stack_pop(vm.stack);
    ds_stack_push(vm.stack, a & b);
}
function __gml_op_bit_xor(vm, inst)
{
    var a = ds_stack_pop(vm.stack), b = ds_stack_pop(vm.stack);
    ds_stack_push(vm.stack, a ^ b);
}
function __gml_op_bit_leftshift(vm, inst)
{
    var a = ds_stack_pop(vm.stack), b = ds_stack_pop(vm.stack);
    ds_stack_push(vm.stack, a << b);
}
function __gml_op_bit_rightshift(vm, inst)
{
    var a = ds_stack_pop(vm.stack), b = ds_stack_pop(vm.stack);
    ds_stack_push(vm.stack, a >> b);
}
function __gml_op_bit_negate(vm, inst)
{
    ds_stack_push(vm.stack, ~ds_stack_pop(vm.stack));
}

// scoping, and instance stuff
function __gml_op_pushself(vm, inst) { ds_stack_push(vm.stack, vm.cur_env) }
function __gml_op_pushother(vm, inst) { ds_stack_push(vm.stack, vm.other_env) }
function __gml_op_pushenv(vm, inst) { vm.PushEnv(ds_stack_pop(vm.stack)) }
function __gml_op_popenv(vm, inst) { vm.PopEnv(); }

function __gml_guardedop_pushenv(vm, inst)
{
	var env = ds_stack_pop(vm.stack);
	if vm.compiled_program.blacklist.IsAllowedAggressive(env)
		vm.PushEnv(env)
	else
		throw "Trying to access a blacklisted object"
}

// struct functions work on instances too!
function __gml_op_setvar(vm, inst) 
{
    var varname = inst[1];
    var data = ds_stack_pop(vm.stack);
    
    variable_instance_set(vm.cur_env, varname, data);
}
function __gml_op_pushvar(vm, inst) 
{
    var varname = inst[1];

    // User script (unbound)
    if (vm.compiled_program.Has(varname))
        return __gml_op_pushscript(vm, inst);

    // active script's own statics struct
    if (!is_undefined(vm.__local_statics_ref) && struct_exists(vm.__local_statics_ref, varname))
    {
        ds_stack_push(vm.stack, vm.__local_statics_ref[$ varname]);
        return;
    }
	
	// Instance/struct variable on cur_env
    var venv = vm.cur_env;
    if (variable_instance_exists(venv, varname))
    {
        ds_stack_push(vm.stack, variable_instance_get(venv, varname));
        return;
    }
	
    // Prototype static chain on cur_env FIRST
    var root = __gml_static_get_real(venv);
    while (is_struct(root))
    {
        if (struct_exists(root, varname))
        {
            ds_stack_push(vm.stack, root[$ varname]);
            return;
        }
        root = __gml_static_get_real(root);
    }

    throw $"Variable '{varname}' not found in current scope!";
}


function __gml_op_popenv_stack(vm, inst)
{
    ds_stack_push(vm.stack, vm.PopEnv())
}
function __gml_op_setvar_stack(vm, inst) 
{
    var name = ds_stack_pop(vm.stack);
    var value = ds_stack_pop(vm.stack);
    
    variable_instance_set(vm.cur_env, name, value);
}
function __gml_op_pushvar_stack(vm, inst) 
{ 
    var name = ds_stack_pop(vm.stack);
    var venv = vm.cur_env;

    // Direct instance/struct variable
    if (variable_instance_exists(venv, name))
    {
        ds_stack_push(vm.stack, variable_instance_get(venv, name));
        return;
    }
    
    // Prototype static chain on cur_env
    var root = __gml_static_get_real(venv);
    while (is_struct(root))
    {
        if (struct_exists(root, name))
        {
            ds_stack_push(vm.stack, root[$ name]);
            return;
        }
        root = __gml_static_get_real(root);
    }

    ds_stack_push(vm.stack, undefined);
}

// locals
function __gml_op_setlocal(vm, inst) 
{
    var _id = inst[1]
    vm.locals[_id] = ds_stack_pop(vm.stack)
}
function __gml_op_setstatic(vm, inst)
{
	var _name = inst[1]
	vm.__local_statics_ref[$ _name] = ds_stack_pop(vm.stack)
	vm.__local_statics_attendance_ref[$ _name] = true;
}
function __gml_op_pushstatic_is_set(vm, inst)
{
	var _name = inst[1]
	ds_stack_push(vm.stack, struct_exists(vm.__local_statics_attendance_ref, _name))
}
function __gml_op_pushlocal(vm, inst) 
{
    var _id = inst[1]
	
    ds_stack_push(vm.stack, vm.locals[_id])
}
function __gml_op_pushstatic(vm, inst)
{
	var _name = inst[1]
	ds_stack_push(vm.stack, vm.__local_statics_ref[$ _name])
}
function __gml_op_setlocal_nullish(vm, inst)
{
    var _id = inst[1];
    var _value = ds_stack_pop(vm.stack);

    vm.locals[_id] ??= _value;
}
// more set/gets
function __gml_op_setarray(vm, inst) 
{
	var array = ds_stack_pop(vm.stack);
	var index = ds_stack_pop(vm.stack);

	array[index] = ds_stack_pop(vm.stack)
}
function __gml_op_getarray(vm, inst) 
{
	var array = ds_stack_pop(vm.stack);
	var index = ds_stack_pop(vm.stack);
	
	__gml_Crash_if_Undef(vm, array)
	ds_stack_push(vm.stack, array[index])
}
function __gml_op_setmap(vm, inst) 
{
	var map = ds_stack_pop(vm.stack);
	var index = ds_stack_pop(vm.stack);
	
	map[? index] = ds_stack_pop(vm.stack);
}
function __gml_op_getmap(vm, inst) 
{
	var map = ds_stack_pop(vm.stack);
	var index = ds_stack_pop(vm.stack);
	
	ds_stack_push(vm.stack,  map[? index])
}
function __gml_op_setlist(vm, inst) 
{
	var list = ds_stack_pop(vm.stack);
	var index = ds_stack_pop(vm.stack);
	
	list[| index] = ds_stack_pop(vm.stack);
}
function __gml_op_getlist(vm, inst) 
{
	var list = ds_stack_pop(vm.stack);
	var index = ds_stack_pop(vm.stack);
	
	ds_stack_push(vm.stack, list[| index])
}
function __gml_op_setgrid(vm, inst) 
{ 
	var grid = ds_stack_pop(vm.stack);
	var ypos = ds_stack_pop(vm.stack);
	var xpos = ds_stack_pop(vm.stack);
	
	grid[# xpos, ypos] = ds_stack_pop(vm.stack);
}
function __gml_op_getgrid(vm, inst) 
{ 
	var grid = ds_stack_pop(vm.stack);
	var ypos = ds_stack_pop(vm.stack);
	var xpos = ds_stack_pop(vm.stack);
	
	ds_stack_push(vm.stack, grid[# xpos, ypos])
}

// script stuff
#macro __gml_Inheritance_Mode "$$__gml_Inheriting"
#macro __gml_Method_Signature "$$__gml_Method_Signature"
function __gml_vm_function()
{
	if (!variable_instance_exists(self, __gml_Method_Signature))
	{
		throw "The gml.gml data for this function has been wiped. Please refrain from using the base 'method' functions. Current environment: " + string(asset_get_index("@@This@@")())
	}
	
	// "OH MY GOD, HERESY! BLASPHEMY! LOOK AT THIS IDIOT INITIALIZE A WHOLE NEW VM!!"
	// say you make a callstack list to not have to allocate a whole new vm,
	// then you tell yourself "hmm, i could clean this up with a struct"
	// then you make a constructor that builds that callstack struct inside of that list
	// now you have this but with a list push/pop instead of a recursive call
	// now benchmark list vs function calls in GML
	var embedded_vm = new gmlVM(compiled_program, current_env ?? other);
	embedded_vm.__Load(origin_script);
	
	var _argcount = argument_count;
	var _my_arglen = array_length(argument_ids);
	var _arg_local_ids = []
	
	for (var i = 0; i < _argcount; i++)
	{
		var value = argument[i];
		
		if i < _my_arglen
		{
			// this argument is clearly defined by the user with a local slot
			var _local_id = argument_ids[i];
			embedded_vm.locals[_local_id] = value;
			_arg_local_ids[i] = _local_id;
		}
		else
		{
			// we are overflowing with arguments, allocate a new slot
			var _extraslot_id = array_length(embedded_vm.locals);
			embedded_vm.locals[_extraslot_id] = value;
			_arg_local_ids[i] = _extraslot_id;
		}
	}
	embedded_vm.argcount = _argcount;
	embedded_vm.argument_local_ids = _arg_local_ids;
	
	var returned = embedded_vm.__Execute()
	
	return returned;
}
function __gml_vm_constructor() constructor
{
	// normally, the method's self gets shifted back to "other" when a constructor
	// really weird I know
	var _meta = other;
	var _workspace = self;
	var _argoffset = 0;
	
	var _is_being_inherited_from = argument_count > 0 && argument[0] == __gml_Inheritance_Mode;
	if _is_being_inherited_from
	{
		// when this is on, "self" is now the method's contents, aka theyre swapped
		// since now, we're executing this constructor as if it were a normal function
		_meta = self;
		_workspace = other;
		_argoffset++;
	}
	
	// a constructor is just a goofy struct builder, so we build inside of current_env
	_meta.current_env = _workspace;
	
	// cuz argument isnt an array for some reason...
	var args = [];
	for (; _argoffset < argument_count; ++_argoffset)
		array_push(args, argument[_argoffset]);
	
	// setup constructor
	with _meta
		script_execute_ext(__gml_vm_function, args);
}
function __gml_op_attach_statics(vm, inst)
{
	var _statics = vm.__local_statics_ref;
	var _existing_chain = __gml_static_get_real(vm.cur_env);
	static_set(vm.cur_env, _statics);
	if (__gml_static_get_real(_statics) != _existing_chain && _statics != _existing_chain)
		static_set(_statics, _existing_chain);
}
function __gml_op_pushmethod(vm, inst) { return __gml_op_pushfunction_internal(vm, inst, true) }
function __gml_op_pushscript(vm, inst) { return __gml_op_pushfunction_internal(vm, inst, false) }
function __gml_op_pushfunction_internal(vm, inst, is_bound) 
{
	// build an actual function that will call the script
	var origin_script = inst[1]
	var _metadata = vm.compiled_program.GetData(origin_script)
	var is_constructor = _metadata.is_constructor, argument_ids = _metadata.arg_ids;
	
	var _scope = {
		compiled_program: vm.compiled_program,
		origin_script,
		is_constructor,
		argument_ids,
		current_env: is_bound ? vm.cur_env : undefined,
	}
	_scope[$ __gml_Method_Signature] = 1;
	var _method = __gml_method_real(_scope, is_constructor ? __gml_vm_constructor : __gml_vm_function)
	
	ds_stack_push(vm.stack, _method)
}

// globals
function __gml_op_setglobal(vm, inst)
{
	var name = inst[1], val = ds_stack_pop(vm.stack)
	variable_global_set(name, val)
}
function __gml_op_pushglobal(vm, inst)
{
	var name = inst[1];
	ds_stack_push(vm.stack, variable_global_get(name))
}
function __gml_op_push_globalenv(vm, inst)
{
	ds_stack_push(vm.stack, global)
}

// builtin stuff
function __gml_op_push_argcount(vm, inst) { ds_stack_push(vm.stack, vm.argcount) }
function __gml_op_setargument(vm, inst)
{
	var _stack = vm.stack
	var _argidx = ds_stack_pop(_stack), _value = ds_stack_pop(vm.stack)
	
	if _argidx >= vm.argcount
		throw "Cannot set an argument with an index that exceeds the amount of received arguments";
	
	var _arg_local_id = vm.argument_local_ids[_argidx]
	
	vm.locals[_arg_local_id] = _value
}
function __gml_op_pushargument(vm, inst)
{
	var _stack = vm.stack
	var _argidx = ds_stack_pop(_stack)
	
	if _argidx >= vm.argcount
	{
		ds_stack_push(_stack, undefined)
		return;
	}
	
	var _arg_local_id = vm.argument_local_ids[_argidx]
	
	ds_stack_push(_stack, vm.locals[_arg_local_id])
}

// with loops
function __gml_op_push_withiterator(vm, inst)
{
	// the whole idea here is that the stack is guaranteed to stay balanced (it is FILO)
	// so we actually use that fact to let the iterator linger, we can then just check on it
	// when the time's right
	// since we are extremely tight on cycles, we need special instructions everywhere
	var _target = ds_stack_pop(vm.stack)
	ds_stack_push(vm.stack, new __gml_vm_WithIterator(_target))
}

function __gml_op_push_withiterator_step(vm, inst)
{
	// we pray that the stars align and it is there
	var _iterator = ds_stack_top(vm.stack)
	// checking costs too many cycles. screw it
	ds_stack_push(vm.stack, _iterator.Step(vm));
}

// function calling
function __gml_op_call_internal(vm, func, args, inherit_mode, offset = 0, num_args = 0xffff)
{
	with (vm.other_env)
	    with (vm.cur_env)
	    {
	    	// explanation in constructor template
	    	if inherit_mode
        		array_insert(args, 0, __gml_Inheritance_Mode)

			var ret = method_call(func, args, offset, num_args)
	        ds_stack_push(vm.stack, ret)
	        return; // sometimes the with doesn't run with invalid scoping, so
	    }
	    
	throw $"__gml_op_call failed: invalid cur_env ({vm.cur_env}) or other_env ({vm.other_env})";
	// ds_stack_push(vm.stack, undefined)
}
function __gml_op_callnew_internal(vm, func, args)
{
	with (vm.cur_env)
    {
        var _inst = {};
        var _meth_self = __gml_method_get_self_real(func);
        var _raw_fn = method_get_index(func);
        
        with (_meth_self)
            with (_inst)
                script_execute_ext(_raw_fn, args);
        
        ds_stack_push(vm.stack, _inst);
        return;
    }
    
    throw $"__gml_op_callnew failed: invalid cur_env ({vm.cur_env}) or other_env ({vm.other_env})";
}

function __gml_op_call(vm, inst) 
{
    var argcount = inst[1], inheritance_mode = inst[2]
    var func = ds_stack_pop(vm.stack)
    var args = []
    repeat argcount
        array_push(args, ds_stack_pop(vm.stack))
    
    __gml_op_call_internal(vm, func, args, inheritance_mode)
}
function __gml_op_callmethod(vm, inst)
{
	__gml_op_call(vm, inst)
	vm.PopEnv()
}
function __gml_op_callnew(vm, inst)
{
	var argcount = inst[1]
    var func = ds_stack_pop(vm.stack);
    var args = [];
    repeat argcount
        array_push(args, ds_stack_pop(vm.stack));
    
    __gml_op_callnew_internal(vm, func, args)
}

// special blacklist-aware instructions
function __gml_guardedop_call(vm, inst)
{
	var argcount = inst[1], inheritance_mode = inst[2]
    var func = ds_stack_pop(vm.stack)
    var args = []
    repeat argcount
        array_push(args, ds_stack_pop(vm.stack))
    var argoffset = 0;
        
    while func == script_execute_ext || func == script_execute || func == method_call
    {
    	if func == script_execute
    	{
    		// because its variadic
    		func = args[argoffset++]
    		argcount--
    	}
    	else
    	{
    		// the first argument at this relative position is the function
    		func = args[argoffset]
    		
    		// not very clean but does the trick in these times of need
    		var new_offset = argcount > 2 ? args[argoffset + 2] : 0
    		var new_args = argcount > 1 ? args[argoffset + 1] : [], new_args_len = array_length(new_args)
    		if (new_offset < 0) // negative offsets are anchored to the right
    			new_offset = max(0, new_args_len + new_offset)
    		var new_argcount = argcount > 3 ? args[argoffset + 3] : max(0, new_args_len - new_offset)
    		args = new_args;
    		argcount = new_argcount;
    		argoffset = new_offset;
    	}
    }
    
    // Most of the time this will be allowed so we assume the likely condition sooner
    // and save ourselves a negation
    if vm.compiled_program.blacklist.IsAllowedAggressive(func)
    	__gml_op_call_internal(vm, func, args, inheritance_mode, argoffset, argcount)
    else
    	throw $"Attempted to call blacklisted function."
}
function __gml_guardedop_callmethod(vm, inst)
{
	__gml_guardedop_call(vm, inst)
	vm.PopEnv()
}
function __gml_guardedop_callnew(vm, inst)
{
	var argcount = inst[1]
    var func = ds_stack_pop(vm.stack);
    var args = [];
    repeat argcount
        array_push(args, ds_stack_pop(vm.stack));
        
    if func == script_execute_ext || func == script_execute || func == method_call
    	throw $"Cannot 'new' a non-constructor."
    
    // Most of the time this will be allowed so we assume the likely condition sooner
    // and save ourselves a negation
    if vm.compiled_program.blacklist.IsAllowedAggressive(func)
    	__gml_op_callnew_internal(vm, func, args)
    else
    	throw $"Attempted to call blacklisted function."
}

// constant pushes
function __gml_op_pushconst(vm, inst) { ds_stack_push(vm.stack, inst[1]); }
function __gml_op_pushundefined(vm, inst) { ds_stack_push(vm.stack, undefined); }

// returns
function __gml_op_ret(vm, inst)
{
    var val = ds_stack_pop(vm.stack);
    vm.Return(val);
}
function __gml_op_retundefined(vm, inst) 
{
    vm.Return();
}

// misc
function __gml_op_build_array(vm, inst) 
{
	var count = inst[1]
	var arr = []
	repeat count
		array_push(arr, ds_stack_pop(vm.stack))
	ds_stack_push(vm.stack, arr)
}
function __gml_op_pushenv_emptystruct(vm, inst) { vm.PushEnv({}); }
function __gml_op_pop(vm, inst) { ds_stack_pop(vm.stack); }
function __gml_op_dup(vm, inst) { ds_stack_push(vm.stack, ds_stack_top(vm.stack)) }
function __gml_op_dup2(vm, inst) 
{ 
	// FUN FACT: I benchmarked this, its faster than using arrays (VM quirk)
	var stack = vm.stack;
    var _top = ds_stack_pop(stack);
    var _below_top = ds_stack_top(stack);
    ds_stack_push(stack, _top, _below_top, _top)
}
function __gml_op_dup3(vm, inst)
{
	// lol
    var stack = vm.stack;
    var _a = ds_stack_pop(stack);
    var _b = ds_stack_pop(stack);
    var _c = ds_stack_top(stack);
    ds_stack_push(stack, _b, _a, _c, _b, _a);
}
function __gml_op_bury2(vm, inst)
{
    var stack = vm.stack;
    var _val = ds_stack_pop(stack);
    var _a = ds_stack_pop(stack);
    var _b = ds_stack_pop(stack);
    ds_stack_push(stack, _val, _b, _a);
}
function __gml_op_bury3(vm, inst)
{
    var stack = vm.stack;
    var _val = ds_stack_pop(stack);
    var _a = ds_stack_pop(stack);
    var _b = ds_stack_pop(stack);
    var _c = ds_stack_pop(stack);
    ds_stack_push(stack, _val, _c, _b, _a);
}
// oh GOD 2 buries werent enough
function __gml_op_bury4(vm, inst)
{
    var stack = vm.stack;
    var _val = ds_stack_pop(stack);
    var _a = ds_stack_pop(stack);
    var _b = ds_stack_pop(stack);
    var _c = ds_stack_pop(stack);
    var _d = ds_stack_pop(stack);
    ds_stack_push(stack, _val, _d, _c, _b, _a);
}

function __gml_op_swap(vm, inst)
{
    var stack = vm.stack;
    var _top = ds_stack_pop(stack);
    var _second = ds_stack_pop(stack);
    ds_stack_push(stack, _top, _second);
}

// error handling
function __gml_op_throw(vm, inst) { throw ds_stack_pop(vm.stack); }
function __gml_op_trycatch_push(vm, inst)
{
	var _catch_location = inst[1]
	vm.PushTryCatch(_catch_location)
}
function __gml_op_trycatch_pop(vm, inst) { vm.PopTryCatch(); }

#region generated builtin opcode sludge
function __gml_op_push_font_texture_page_size(vm, inst) { ds_stack_push(vm.stack, font_texture_page_size); }
function __gml_op_set_font_texture_page_size(vm, inst) { font_texture_page_size = ds_stack_pop(vm.stack); }
function __gml_op_push_instance_count(vm, inst) { ds_stack_push(vm.stack, instance_count); }
function __gml_op_push_instance_id(vm, inst) { var _ind = ds_stack_pop(vm.stack); ds_stack_push(vm.stack, instance_id[_ind]); }
function __gml_op_push_alarm(vm, inst) { var _ind = ds_stack_pop(vm.stack); with (vm.cur_env) { ds_stack_push(vm.stack, alarm[_ind]); } }
function __gml_op_set_alarm(vm, inst) { var _ind = ds_stack_pop(vm.stack), _v = ds_stack_pop(vm.stack); with (vm.cur_env) { alarm[_ind] = _v; } }
function __gml_op_push_depth(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, depth); } }
function __gml_op_set_depth(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { depth = _v; } }
function __gml_op_push_direction(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, direction); } }
function __gml_op_set_direction(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { direction = _v; } }
function __gml_op_push_friction(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, friction); } }
function __gml_op_set_friction(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { friction = _v; } }
function __gml_op_push_gravity(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, gravity); } }
function __gml_op_set_gravity(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { gravity = _v; } }
function __gml_op_push_gravity_direction(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, gravity_direction); } }
function __gml_op_set_gravity_direction(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { gravity_direction = _v; } }
function __gml_op_push_id(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, id); } }
function __gml_op_push_layer(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, layer); } }
function __gml_op_set_layer(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { layer = _v; } }
function __gml_op_push_on_ui_layer(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, on_ui_layer); } }
function __gml_op_push_solid(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, solid); } }
function __gml_op_set_solid(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { solid = _v; } }
function __gml_op_push_speed(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, speed); } }
function __gml_op_set_speed(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { speed = _v; } }
function __gml_op_push_managed(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, managed); } }
function __gml_op_push_xprevious(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, xprevious); } }
function __gml_op_set_xprevious(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { xprevious = _v; } }
function __gml_op_push_xstart(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, xstart); } }
function __gml_op_set_xstart(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { xstart = _v; } }
function __gml_op_push_yprevious(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, yprevious); } }
function __gml_op_set_yprevious(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { yprevious = _v; } }
function __gml_op_push_ystart(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, ystart); } }
function __gml_op_set_ystart(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { ystart = _v; } }
function __gml_op_push_object_index(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, object_index); } }
function __gml_op_push_event_number(vm, inst) { ds_stack_push(vm.stack, event_number); }
function __gml_op_push_event_object(vm, inst) { ds_stack_push(vm.stack, event_object); }
function __gml_op_push_event_type(vm, inst) { ds_stack_push(vm.stack, event_type); }
function __gml_op_push_path_endaction(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, path_endaction); } }
function __gml_op_set_path_endaction(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { path_endaction = _v; } }
function __gml_op_push_path_index(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, path_index); } }
function __gml_op_push_path_orientation(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, path_orientation); } }
function __gml_op_set_path_orientation(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { path_orientation = _v; } }
function __gml_op_push_path_position(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, path_position); } }
function __gml_op_set_path_position(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { path_position = _v; } }
function __gml_op_push_path_positionprevious(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, path_positionprevious); } }
function __gml_op_set_path_positionprevious(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { path_positionprevious = _v; } }
function __gml_op_push_path_scale(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, path_scale); } }
function __gml_op_set_path_scale(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { path_scale = _v; } }
function __gml_op_push_path_speed(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, path_speed); } }
function __gml_op_set_path_speed(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { path_speed = _v; } }
function __gml_op_push_room(vm, inst) { ds_stack_push(vm.stack, room); }
function __gml_op_set_room(vm, inst) { room = ds_stack_pop(vm.stack); }
function __gml_op_push_room_first(vm, inst) { ds_stack_push(vm.stack, room_first); }
function __gml_op_push_room_height(vm, inst) { ds_stack_push(vm.stack, room_height); }
function __gml_op_set_room_height(vm, inst) { room_height = ds_stack_pop(vm.stack); }
function __gml_op_push_room_last(vm, inst) { ds_stack_push(vm.stack, room_last); }
function __gml_op_push_room_persistent(vm, inst) { ds_stack_push(vm.stack, room_persistent); }
function __gml_op_set_room_persistent(vm, inst) { room_persistent = ds_stack_pop(vm.stack); }
function __gml_op_push_room_width(vm, inst) { ds_stack_push(vm.stack, room_width); }
function __gml_op_set_room_width(vm, inst) { room_width = ds_stack_pop(vm.stack); }
function __gml_op_push_in_sequence(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, in_sequence); } }
function __gml_op_set_in_sequence(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { in_sequence = _v; } }
function __gml_op_push_sequence_instance(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, sequence_instance); } }
function __gml_op_push_drawn_by_sequence(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, drawn_by_sequence); } }
function __gml_op_set_drawn_by_sequence(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { drawn_by_sequence = _v; } }
function __gml_op_push_bbox_bottom(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, bbox_bottom); } }
function __gml_op_push_bbox_left(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, bbox_left); } }
function __gml_op_push_bbox_right(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, bbox_right); } }
function __gml_op_push_bbox_top(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, bbox_top); } }
function __gml_op_push_image_alpha(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, image_alpha); } }
function __gml_op_set_image_alpha(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { image_alpha = _v; } }
function __gml_op_push_image_angle(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, image_angle); } }
function __gml_op_set_image_angle(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { image_angle = _v; } }
function __gml_op_push_image_blend(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, image_blend); } }
function __gml_op_set_image_blend(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { image_blend = _v; } }
function __gml_op_push_image_index(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, image_index); } }
function __gml_op_set_image_index(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { image_index = _v; } }
function __gml_op_push_image_number(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, image_number); } }
function __gml_op_push_image_speed(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, image_speed); } }
function __gml_op_set_image_speed(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { image_speed = _v; } }
function __gml_op_push_image_xscale(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, image_xscale); } }
function __gml_op_set_image_xscale(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { image_xscale = _v; } }
function __gml_op_push_image_yscale(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, image_yscale); } }
function __gml_op_set_image_yscale(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { image_yscale = _v; } }
function __gml_op_push_mask_index(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, mask_index); } }
function __gml_op_set_mask_index(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { mask_index = _v; } }
function __gml_op_push_sprite_height(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, sprite_height); } }
function __gml_op_push_sprite_index(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, sprite_index); } }
function __gml_op_set_sprite_index(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { sprite_index = _v; } }
function __gml_op_push_sprite_width(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, sprite_width); } }
function __gml_op_push_sprite_xoffset(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, sprite_xoffset); } }
function __gml_op_push_sprite_yoffset(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, sprite_yoffset); } }
function __gml_op_push_timeline_index(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, timeline_index); } }
function __gml_op_set_timeline_index(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { timeline_index = _v; } }
function __gml_op_push_timeline_loop(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, timeline_loop); } }
function __gml_op_set_timeline_loop(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { timeline_loop = _v; } }
function __gml_op_push_timeline_position(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, timeline_position); } }
function __gml_op_set_timeline_position(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { timeline_position = _v; } }
function __gml_op_push_timeline_running(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, timeline_running); } }
function __gml_op_set_timeline_running(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { timeline_running = _v; } }
function __gml_op_push_timeline_speed(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, timeline_speed); } }
function __gml_op_set_timeline_speed(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { timeline_speed = _v; } }
function __gml_op_push_view_camera(vm, inst) { var _ind = ds_stack_pop(vm.stack); ds_stack_push(vm.stack, view_camera[_ind]); }
function __gml_op_set_view_camera(vm, inst) { var _ind = ds_stack_pop(vm.stack), _v = ds_stack_pop(vm.stack); view_camera[_ind] = _v; }
function __gml_op_push_view_current(vm, inst) { ds_stack_push(vm.stack, view_current); }
function __gml_op_push_view_enabled(vm, inst) { ds_stack_push(vm.stack, view_enabled); }
function __gml_op_set_view_enabled(vm, inst) { view_enabled = ds_stack_pop(vm.stack); }
function __gml_op_push_view_hport(vm, inst) { var _ind = ds_stack_pop(vm.stack); ds_stack_push(vm.stack, view_hport[_ind]); }
function __gml_op_set_view_hport(vm, inst) { var _ind = ds_stack_pop(vm.stack), _v = ds_stack_pop(vm.stack); view_hport[_ind] = _v; }
function __gml_op_push_view_surface_id(vm, inst) { var _ind = ds_stack_pop(vm.stack); ds_stack_push(vm.stack, view_surface_id[_ind]); }
function __gml_op_set_view_surface_id(vm, inst) { var _ind = ds_stack_pop(vm.stack), _v = ds_stack_pop(vm.stack); view_surface_id[_ind] = _v; }
function __gml_op_push_view_visible(vm, inst) { var _ind = ds_stack_pop(vm.stack); ds_stack_push(vm.stack, view_visible[_ind]); }
function __gml_op_set_view_visible(vm, inst) { var _ind = ds_stack_pop(vm.stack), _v = ds_stack_pop(vm.stack); view_visible[_ind] = _v; }
function __gml_op_push_view_wport(vm, inst) { var _ind = ds_stack_pop(vm.stack); ds_stack_push(vm.stack, view_wport[_ind]); }
function __gml_op_set_view_wport(vm, inst) { var _ind = ds_stack_pop(vm.stack), _v = ds_stack_pop(vm.stack); view_wport[_ind] = _v; }
function __gml_op_push_view_xport(vm, inst) { var _ind = ds_stack_pop(vm.stack); ds_stack_push(vm.stack, view_xport[_ind]); }
function __gml_op_set_view_xport(vm, inst) { var _ind = ds_stack_pop(vm.stack), _v = ds_stack_pop(vm.stack); view_xport[_ind] = _v; }
function __gml_op_push_view_yport(vm, inst) { var _ind = ds_stack_pop(vm.stack); ds_stack_push(vm.stack, view_yport[_ind]); }
function __gml_op_set_view_yport(vm, inst) { var _ind = ds_stack_pop(vm.stack), _v = ds_stack_pop(vm.stack); view_yport[_ind] = _v; }
function __gml_op_push_debug_mode(vm, inst) { ds_stack_push(vm.stack, debug_mode); }
function __gml_op_push_fps(vm, inst) { ds_stack_push(vm.stack, fps); }
function __gml_op_push_fps_real(vm, inst) { ds_stack_push(vm.stack, fps_real); }
function __gml_op_push_application_surface(vm, inst) { ds_stack_push(vm.stack, application_surface); }
function __gml_op_push_program_directory(vm, inst) { ds_stack_push(vm.stack, program_directory); }
function __gml_op_push_temp_directory(vm, inst) { ds_stack_push(vm.stack, temp_directory); }
function __gml_op_push_cache_directory(vm, inst) { ds_stack_push(vm.stack, cache_directory); }
function __gml_op_push_working_directory(vm, inst) { ds_stack_push(vm.stack, working_directory); }
function __gml_op_push_event_data(vm, inst) { ds_stack_push(vm.stack, event_data); }
function __gml_op_push_keyboard_key(vm, inst) { ds_stack_push(vm.stack, keyboard_key); }
function __gml_op_set_keyboard_key(vm, inst) { keyboard_key = ds_stack_pop(vm.stack); }
function __gml_op_push_keyboard_lastchar(vm, inst) { ds_stack_push(vm.stack, keyboard_lastchar); }
function __gml_op_set_keyboard_lastchar(vm, inst) { keyboard_lastchar = ds_stack_pop(vm.stack); }
function __gml_op_push_keyboard_lastkey(vm, inst) { ds_stack_push(vm.stack, keyboard_lastkey); }
function __gml_op_set_keyboard_lastkey(vm, inst) { keyboard_lastkey = ds_stack_pop(vm.stack); }
function __gml_op_push_keyboard_string(vm, inst) { ds_stack_push(vm.stack, keyboard_string); }
function __gml_op_set_keyboard_string(vm, inst) { keyboard_string = ds_stack_pop(vm.stack); }
function __gml_op_push_mouse_button(vm, inst) { ds_stack_push(vm.stack, mouse_button); }
function __gml_op_set_mouse_button(vm, inst) { mouse_button = ds_stack_pop(vm.stack); }
function __gml_op_push_mouse_lastbutton(vm, inst) { ds_stack_push(vm.stack, mouse_lastbutton); }
function __gml_op_set_mouse_lastbutton(vm, inst) { mouse_lastbutton = ds_stack_pop(vm.stack); }
function __gml_op_push_mouse_x(vm, inst) { ds_stack_push(vm.stack, mouse_x); }
function __gml_op_push_mouse_y(vm, inst) { ds_stack_push(vm.stack, mouse_y); }
function __gml_op_push_cursor_sprite(vm, inst) { ds_stack_push(vm.stack, cursor_sprite); }
function __gml_op_set_cursor_sprite(vm, inst) { cursor_sprite = ds_stack_pop(vm.stack); }
function __gml_op_push_game_display_name(vm, inst) { ds_stack_push(vm.stack, game_display_name); }
function __gml_op_push_game_id(vm, inst) { ds_stack_push(vm.stack, game_id); }
function __gml_op_push_game_project_name(vm, inst) { ds_stack_push(vm.stack, game_project_name); }
function __gml_op_push_game_save_id(vm, inst) { ds_stack_push(vm.stack, game_save_id); }
function __gml_op_push_current_day(vm, inst) { ds_stack_push(vm.stack, current_day); }
function __gml_op_push_current_hour(vm, inst) { ds_stack_push(vm.stack, current_hour); }
function __gml_op_push_current_minute(vm, inst) { ds_stack_push(vm.stack, current_minute); }
function __gml_op_push_current_month(vm, inst) { ds_stack_push(vm.stack, current_month); }
function __gml_op_push_current_second(vm, inst) { ds_stack_push(vm.stack, current_second); }
function __gml_op_push_current_time(vm, inst) { ds_stack_push(vm.stack, current_time); }
function __gml_op_push_current_weekday(vm, inst) { ds_stack_push(vm.stack, current_weekday); }
function __gml_op_push_current_year(vm, inst) { ds_stack_push(vm.stack, current_year); }
function __gml_op_push_delta_time(vm, inst) { ds_stack_push(vm.stack, delta_time); }
function __gml_op_push_os_browser(vm, inst) { ds_stack_push(vm.stack, os_browser); }
function __gml_op_push_os_device(vm, inst) { ds_stack_push(vm.stack, os_device); }
function __gml_op_push_os_type(vm, inst) { ds_stack_push(vm.stack, os_type); }
function __gml_op_push_os_version(vm, inst) { ds_stack_push(vm.stack, os_version); }
function __gml_op_push_phy_active(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_active); } }
function __gml_op_set_phy_active(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { phy_active = _v; } }
function __gml_op_push_phy_angular_damping(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_angular_damping); } }
function __gml_op_set_phy_angular_damping(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { phy_angular_damping = _v; } }
function __gml_op_push_phy_angular_velocity(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_angular_velocity); } }
function __gml_op_set_phy_angular_velocity(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { phy_angular_velocity = _v; } }
function __gml_op_push_phy_bullet(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_bullet); } }
function __gml_op_set_phy_bullet(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { phy_bullet = _v; } }
function __gml_op_push_phy_collision_points(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_collision_points); } }
function __gml_op_push_phy_collision_x(vm, inst) { var _ind = ds_stack_pop(vm.stack); with (vm.cur_env) { ds_stack_push(vm.stack, phy_collision_x[_ind]); } }
function __gml_op_push_phy_collision_y(vm, inst) { var _ind = ds_stack_pop(vm.stack); with (vm.cur_env) { ds_stack_push(vm.stack, phy_collision_y[_ind]); } }
function __gml_op_push_phy_col_normal_x(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_col_normal_x); } }
function __gml_op_push_phy_col_normal_y(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_col_normal_y); } }
function __gml_op_push_phy_com_x(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_com_x); } }
function __gml_op_push_phy_com_y(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_com_y); } }
function __gml_op_push_phy_dynamic(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_dynamic); } }
function __gml_op_push_phy_fixed_rotation(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_fixed_rotation); } }
function __gml_op_set_phy_fixed_rotation(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { phy_fixed_rotation = _v; } }
function __gml_op_push_phy_inertia(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_inertia); } }
function __gml_op_push_phy_kinematic(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_kinematic); } }
function __gml_op_push_phy_linear_damping(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_linear_damping); } }
function __gml_op_set_phy_linear_damping(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { phy_linear_damping = _v; } }
function __gml_op_push_phy_linear_velocity_x(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_linear_velocity_x); } }
function __gml_op_set_phy_linear_velocity_x(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { phy_linear_velocity_x = _v; } }
function __gml_op_push_phy_linear_velocity_y(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_linear_velocity_y); } }
function __gml_op_set_phy_linear_velocity_y(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { phy_linear_velocity_y = _v; } }
function __gml_op_push_phy_mass(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_mass); } }
function __gml_op_push_phy_position_x(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_position_x); } }
function __gml_op_set_phy_position_x(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { phy_position_x = _v; } }
function __gml_op_push_phy_position_xprevious(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_position_xprevious); } }
function __gml_op_push_phy_position_y(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_position_y); } }
function __gml_op_set_phy_position_y(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { phy_position_y = _v; } }
function __gml_op_push_phy_position_yprevious(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_position_yprevious); } }
function __gml_op_push_phy_rotation(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_rotation); } }
function __gml_op_set_phy_rotation(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { phy_rotation = _v; } }
function __gml_op_push_phy_sleeping(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_sleeping); } }
function __gml_op_push_phy_speed(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_speed); } }
function __gml_op_push_phy_speed_x(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_speed_x); } }
function __gml_op_set_phy_speed_x(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { phy_speed_x = _v; } }
function __gml_op_push_phy_speed_y(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, phy_speed_y); } }
function __gml_op_set_phy_speed_y(vm, inst) { var _v = ds_stack_pop(vm.stack); with (vm.cur_env) { phy_speed_y = _v; } }
function __gml_op_push_browser_height(vm, inst) { ds_stack_push(vm.stack, browser_height); }
function __gml_op_push_browser_width(vm, inst) { ds_stack_push(vm.stack, browser_width); }
function __gml_op_push_webgl_enabled(vm, inst) { ds_stack_push(vm.stack, webgl_enabled); }
function __gml_op_push_in_collision_tree(vm, inst) { with (vm.cur_env) { ds_stack_push(vm.stack, in_collision_tree); } }
function __gml_op_push_room_speed(vm, inst) { ds_stack_push(vm.stack, room_speed); }
function __gml_op_set_room_speed(vm, inst) { room_speed = ds_stack_pop(vm.stack); }
function __gml_op_push_score(vm, inst) { ds_stack_push(vm.stack, score); }
function __gml_op_set_score(vm, inst) { score = ds_stack_pop(vm.stack); }
function __gml_op_push_lives(vm, inst) { ds_stack_push(vm.stack, lives); }
function __gml_op_set_lives(vm, inst) { lives = ds_stack_pop(vm.stack); }
function __gml_op_push_health(vm, inst) { ds_stack_push(vm.stack, health); }
function __gml_op_set_health(vm, inst) { health = ds_stack_pop(vm.stack); }
function __gml_op_push_event_action(vm, inst) { ds_stack_push(vm.stack, event_action); }
function __gml_op_push_background_colour(vm, inst) { ds_stack_push(vm.stack, background_colour); }
function __gml_op_set_background_colour(vm, inst) { background_colour = ds_stack_pop(vm.stack); }
function __gml_op_push_background_showcolour(vm, inst) { ds_stack_push(vm.stack, background_showcolour); }
function __gml_op_set_background_showcolour(vm, inst) { background_showcolour = ds_stack_pop(vm.stack); }
function __gml_op_push_background_color(vm, inst) { ds_stack_push(vm.stack, background_color); }
function __gml_op_set_background_color(vm, inst) { background_color = ds_stack_pop(vm.stack); }
function __gml_op_push_background_showcolor(vm, inst) { ds_stack_push(vm.stack, background_showcolor); }
function __gml_op_set_background_showcolor(vm, inst) { background_showcolor = ds_stack_pop(vm.stack); }
function __gml_op_push_display_aa(vm, inst) { ds_stack_push(vm.stack, display_aa); }
function __gml_op_push_async_load(vm, inst) { ds_stack_push(vm.stack, async_load); }
function __gml_op_push_iap_data(vm, inst) { ds_stack_push(vm.stack, iap_data); }
function __gml_op_push_rollback_current_frame(vm, inst) { ds_stack_push(vm.stack, rollback_current_frame); }
function __gml_op_push_rollback_confirmed_frame(vm, inst) { ds_stack_push(vm.stack, rollback_confirmed_frame); }
function __gml_op_push_rollback_event_id(vm, inst) { ds_stack_push(vm.stack, rollback_event_id); }
function __gml_op_push_rollback_event_param(vm, inst) { ds_stack_push(vm.stack, rollback_event_param); }
function __gml_op_push_rollback_game_running(vm, inst) { ds_stack_push(vm.stack, rollback_game_running); }
function __gml_op_push_rollback_api_server(vm, inst) { ds_stack_push(vm.stack, rollback_api_server); }
function __gml_op_push_player_id(vm, inst) { ds_stack_push(vm.stack, player_id); }
function __gml_op_push_player_local(vm, inst) { ds_stack_push(vm.stack, player_local); }
function __gml_op_push_player_avatar_url(vm, inst) { ds_stack_push(vm.stack, player_avatar_url); }
function __gml_op_push_player_avatar_sprite(vm, inst) { ds_stack_push(vm.stack, player_avatar_sprite); }
function __gml_op_push_player_type(vm, inst) { ds_stack_push(vm.stack, player_type); }
function __gml_op_push_player_user_id(vm, inst) { ds_stack_push(vm.stack, player_user_id); }
function __gml_op_push_wallpaper_config(vm, inst) { ds_stack_push(vm.stack, wallpaper_config); }
#endregion

#endregion
