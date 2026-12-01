# Macro DSL: @deftemplate, @deffacts, @fact, @defrule.

const _M = @__MODULE__
_gr(s::Symbol) = GlobalRef(_M, s)

_dslerror(msg, ex) = throw(ArgumentError(string(msg, ": ", ex)))

_stmts(ex) = ex isa Expr && ex.head === :block ?
    Any[x for x in ex.args if !(x isa LineNumberNode)] : Any[ex]

# Split `rel(a, b)` or `rel(x = 1, y = 2)` into (relation, positional args, keyword Exprs).
function _call_parts(ex, what)
    (ex isa Expr && ex.head === :call && ex.args[1] isa Symbol) ||
        _dslerror("expected $what like relation(...)", ex)
    pos = Any[]
    kws = Any[]
    for a in ex.args[2:end]
        if a isa Expr && a.head === :kw
            push!(kws, a)
        elseif a isa Expr && a.head === :parameters
            for p in a.args
                p isa Expr && p.head === :kw ||
                    _dslerror("write slots as slot = value in $what", ex)
                push!(kws, p)
            end
        else
            push!(pos, a)
        end
    end
    return ex.args[1]::Symbol, pos, kws
end

"""
    @deftemplate env relation(slot1, slot2 = default, ...)

Define a template; see [`deftemplate!`](@ref). Default expressions are
evaluated once, when the template is defined.
"""
macro deftemplate(env, spec)
    if spec isa Symbol
        return esc(Expr(:call, _gr(:deftemplate!), env, QuoteNode(spec)))
    end
    (spec isa Expr && spec.head === :call && spec.args[1] isa Symbol) ||
        _dslerror("expected a template like relation(slot, ...)", spec)
    slots = Any[]
    for a in spec.args[2:end]   # slots in written order
        if a isa Symbol
            push!(slots, QuoteNode(a))
        elseif a isa Expr && a.head === :kw && a.args[1] isa Symbol
            push!(slots, Expr(:call, :(=>), QuoteNode(a.args[1]), a.args[2]))
        else
            _dslerror("template slots must be names or name = default", spec)
        end
    end
    return esc(Expr(:call, _gr(:deftemplate!), env, QuoteNode(spec.args[1]), slots...))
end

function _fact_args(spec)
    name, pos, kws = _call_parts(spec, "a fact")
    return QuoteNode(name), pos, kws
end

"""
    @fact env relation(args...)
    @fact env relation(slot = value, ...)

Assert a fact; see [`assert!`](@ref). Arguments are ordinary Julia expressions,
so write symbols as `:red` and refer to variables by name. Inside a rule action,
use `engine` as the environment: `@fact engine adult(n)`.
"""
macro fact(env, spec)
    name, pos, kws = _fact_args(spec)
    return esc(Expr(:call, _gr(:assert!), Expr(:parameters, kws...), env, name, pos...))
end

"""
    @deffacts env name begin
        relation(args...)
        relation(slot = value, ...)
        ...
    end

Define a named group of facts that [`reset!`](@ref) asserts; see [`deffacts!`](@ref).
"""
macro deffacts(env, name, block)
    name isa Symbol || _dslerror("deffacts name must be a symbol", name)
    specs = Any[]
    for st in _stmts(block)
        rel, pos, kws = _fact_args(st)
        push!(specs, Expr(:call, _gr(:FactSpec), Expr(:parameters, kws...), rel, pos...))
    end
    vec = Expr(:ref, _gr(:FactSpec), specs...)
    return esc(Expr(:call, _gr(:deffacts!), env, QuoteNode(name), vec))
end

# ---- @defrule ----

function _constraint_code(ex, vars::Vector{Symbol})
    ex === :_ && return _gr(:ANY)
    ex === :nothing && return nothing
    ex === :missing && return :missing
    if ex isa Symbol
        ex in vars || push!(vars, ex)
        return Expr(:call, _gr(:Var), QuoteNode(ex))
    end
    ex isa QuoteNode && return ex
    (ex isa Number || ex isa AbstractString || ex isa AbstractChar) && return ex
    ex isa Expr && ex.head === :$ && return ex.args[1]
    ex isa Expr && ex.head === :quote && return ex
    _dslerror("unsupported constraint; use a variable, `_`, a literal, or \$(expr) for a computed value", ex)
end

function _pattern_code(ex, vars::Vector{Symbol})
    rel, pos, kws = _call_parts(ex, "a pattern")
    isempty(pos) || isempty(kws) ||
        _dslerror("a pattern can't mix positional and named constraints", ex)
    poscode = Any[_constraint_code(a, vars) for a in pos]
    kwcode = Any[Expr(:kw, k.args[1], _constraint_code(k.args[2], vars)) for k in kws]
    return Expr(:call, _gr(:Pattern), Expr(:parameters, kwcode...), QuoteNode(rel), poscode...)
end

_is_patterncall(ex) = ex isa Expr && ex.head === :call && ex.args[1] isa Symbol &&
    !Base.isoperator(ex.args[1]) && ex.args[1] !== :test && ex.args[1] !== :not

function _classify(ex)
    if ex isa Expr
        if ex.head === :(=) && ex.args[1] isa Symbol && _is_patterncall(ex.args[2])
            return (:bind, ex.args[1], ex.args[2])
        elseif ex.head === :call
            f = ex.args[1]
            if (f === :not || f === :!) && length(ex.args) == 2 && _is_patterncall(ex.args[2])
                return (:not, ex.args[2], nothing)
            elseif f === :test && length(ex.args) == 2
                return (:test, ex.args[2], nothing)
            elseif _is_patterncall(ex)
                return (:pattern, ex, nothing)
            end
        end
    end
    return (:test, ex, nothing)
end

_unpack(m::Symbol, vars) = Any[:($v = $m[$(QuoteNode(v))]) for v in vars]

"""
    @defrule env name [salience = N] begin
        conditions...
    end => begin
        actions...
    end

Define a rule; see [`defrule!`](@ref). Each line of the left-hand side is one
conditional element:

- `relation(x, :red, _)` matches an ordered fact; `relation(slot = x, ...)` a
  template fact. In a pattern, a bare name is a variable, `_` is a wildcard,
  and literals (`"Ann"`, `42`, `:red`) are constants. Use `\$(expr)` to compare
  with a value computed when the rule is defined.
- `f = relation(...)` also binds the matched fact to `f`.
- `not(relation(...))` or `!relation(...)` requires that no fact matches.
- `test(expr)`, or a bare comparison or operator expression such as `a >= 18`,
  is a test on the variables bound so far. Write a plain function call as
  `test(iseven(a))`; otherwise it reads as a pattern.

In the actions, bound variables are local variables and `engine` is the
environment, so you can write `@fact engine done(x)`, `retract!(engine, f)` or
`modify!(engine, f; age = a + 1)`.
"""
macro defrule(env, name, args...)
    name isa Symbol || _dslerror("rule name must be a symbol", name)
    isempty(args) && _dslerror("missing rule body", name)
    body = args[end]
    (body isa Expr && body.head === :call && length(body.args) == 3 && body.args[1] === :(=>)) ||
        _dslerror("rule body must look like `begin ... end => begin ... end`", body)
    salience = 0
    for o in args[1:end-1]
        if o isa Expr && o.head in (:(=), :kw) && o.args[1] === :salience
            salience = o.args[2]
        else
            _dslerror("unknown rule option", o)
        end
    end
    lhs, rhs = body.args[2], body.args[3]
    m = gensym(:match)
    bound = Symbol[]
    conds = Any[]
    for st in _stmts(lhs)
        kind, a, b = _classify(st)
        if kind === :pattern
            push!(conds, _pattern_code(a, bound))
        elseif kind === :bind
            code = _pattern_code(b, bound)
            a in bound && _dslerror("variable $a is already bound", st)
            push!(bound, a)
            push!(conds, Expr(:call, :(=>), QuoteNode(a), code))
        elseif kind === :not
            push!(conds, Expr(:call, _gr(:Not), _pattern_code(a, copy(bound))))
        else
            fn = Expr(:->, m, Expr(:block, _unpack(m, bound)..., a))
            push!(conds, Expr(:call, _gr(:TestCE), fn))
        end
    end
    action = Expr(:->, Expr(:tuple, :engine, m), Expr(:block, _unpack(m, bound)..., rhs, nothing))
    call = Expr(:call, _gr(:defrule!), Expr(:parameters, Expr(:kw, :salience, salience)),
                env, QuoteNode(name), Expr(:vect, conds...), action)
    return esc(call)
end
