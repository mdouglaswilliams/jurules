# CLIPS-style printing.

_showval(io::IO, v::Symbol) = print(io, v)
_showval(io::IO, ::Nothing) = print(io, "nil")
_showval(io::IO, v) = show(io, v)

function _show_body(io::IO, f::Fact)
    print(io, "(", f.relation)
    if f.template === nothing
        for v in f.values
            print(io, " ")
            _showval(io, v)
        end
    else
        for (s, v) in zip(f.template.slots, f.values)
            print(io, " (", s, " ")
            _showval(io, v)
            print(io, ")")
        end
    end
    print(io, ")")
end

function Base.show(io::IO, f::Fact)
    print(io, "f-", f.id, " ")
    _show_body(io, f)
    f.live || print(io, " [retracted]")
end

function Base.show(io::IO, t::Template)
    print(io, "(deftemplate ", t.name)
    for (s, d) in zip(t.slots, t.defaults)
        print(io, " (slot ", s)
        if d !== nothing
            print(io, " (default ")
            _showval(io, d)
            print(io, ")")
        end
        print(io, ")")
    end
    print(io, ")")
end

function Base.show(io::IO, a::Activation)
    print(io, a.salience, " ", a.rule.name, ":")
    parts = String[]
    for (i, n) in enumerate(a.rule.nodes)
        if n isa JoinNode
            push!(parts, "f-$(a.token.facts[i].id)")
        elseif n isa NegativeNode
            push!(parts, "*")
        end
    end
    isempty(parts) || print(io, " ", join(parts, ","))
end

Base.show(io::IO, r::Rule) =
    print(io, "Rule(", r.name, ", salience = ", r.salience, ", ", length(r.conditions), " conditions)")

function Base.show(io::IO, m::Match)
    print(io, "Match(")
    ks = sort!(collect(keys(m.vars)))
    for (i, k) in enumerate(ks)
        i > 1 && print(io, ", ")
        print(io, k, " = ")
        v = m[k]
        v isa Fact ? print(io, "f-", v.id) : show(io, v)
    end
    print(io, ")")
end

Base.show(io::IO, p::Pattern) = print(io, "Pattern(", p.relation,
    isempty(p.slots) ? join((", " * repr(a) for a in p.args)) :
                       join((", $k = $(repr(v))" for (k, v) in p.slots)), ")")

Base.show(io::IO, v::Var) = print(io, "Var(:", v.name, ")")
Base.show(io::IO, ::Wildcard) = print(io, "ANY")

Base.show(io::IO, env::Environment) = print(io, "Environment(",
    length(env.templates), " templates, ", length(env.rules), " rules, ",
    length(env.facts), " facts, ", length(env.agenda), " activations, strategy = :",
    env.strategy, ")")
