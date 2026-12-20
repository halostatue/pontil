#!/usr/bin/env escript

%% Line coverage for a Gleam package on the Erlang target.
%%
%% Run from a package root after `gleam build --target erlang`:
%%
%% ```sh
%% mise run //:cover:erlang:run "$PWD"
%% ```
%%
%% Source modules are found from `src/**/*.gleam` and test modules from
%% `test/**/*_test.gleam`. Only source modules are instrumented. Tests run through eunit
%% directly because gleeunit's main/0 halts the VM before coverage can be analysed; a test
%% module's own `main/0` is not run.
%%
%% Gleam BEAM files carry debug info and line annotations that map to the `.gleam` source,
%% so no translation from generated Erlang is needed. This is line coverage: a line with
%% several branches counts as covered if any of them ran.
%%
%% A module whose instrumentation or analysis fails is reported as UNKNOWN, not 100%.
%% Exits 1 if any test fails.
-mode(compile).

main(Args) ->
    {Flags, Rest} = lists:partition(fun(A) -> A =:= "--details" end, Args),
    Details = Flags =/= [],
    Dir = case Rest of
              [] -> ".";
              [OneDir] -> OneDir;
              [FirstDir | _] -> FirstDir
          end,
    ok = file:set_cwd(Dir),
    Name = package_name(),
    Build = "build/dev/erlang",
    [code:add_patha(D) || D <- filelib:wildcard(Build ++ "/*/ebin")],
    Ebin = filename:join([Build, Name, "ebin"]),
    Src = gleam_modules("src", ""),
    Tests = gleam_modules("test", "_test"),
    {ok, _} = cover:start(),
    Instrumented = [instrument(Ebin, M) || {M, _} <- Src],
    Unknown = sets:from_list([M || {M, false} <- Instrumented]),
    TestResult = eunit:test([M || {M, _} <- Tests], []),
    Report = [report(Ebin, M, File, sets:is_element(M, Unknown)) || {M, File} <- Src],
    if
        Details ->
            [print_uncovered(File, Missed) || {_, File, _, _, Missed, false} <- Report,
                                             Missed =/= []];
        true ->
            ok
    end,
    print_unknown(Report),
    print_summary(Report),
    cover:stop(),
    case TestResult of
        ok -> halt(0);
        _ -> halt(1)
    end.

package_name() ->
    {ok, Bin} = file:read_file("gleam.toml"),
    {match, [Name]} =
        re:run(Bin, "^\\s*name\\s*=\\s*[\"'](\\w+)[\"']",
               [multiline, {capture, all_but_first, list}]),
    Name.

%% {ModuleAtom, SourcePath} for every .gleam file under Dir whose basename
%% ends with Suffix. Gleam module `a/b/c` compiles to Erlang module `a@b@c`.
gleam_modules(Dir, Suffix) ->
    Files = filelib:wildcard(Dir ++ "/**/*" ++ Suffix ++ ".gleam"),
    [{module_name(Dir, F), F} || F <- Files].

module_name(Dir, File) ->
    Base = filename:rootname(string:prefix(File, Dir ++ "/")),
    list_to_atom(lists:flatten(string:replace(Base, "/", "@", all))).

beam(Ebin, M) ->
    filename:join(Ebin, atom_to_list(M) ++ ".beam").

instrument(Ebin, M) ->
    case cover:compile_beam(beam(Ebin, M)) of
        {ok, M} -> {M, true};
        Error ->
            io:format(standard_error, "cover: ~p: ~p~n", [M, Error]),
            {M, false}
    end.

report(Ebin, M, File, Unknown) ->
    case Unknown of
        true ->
            {M, File, 0, 0, [], true};
        false ->
            {ok, Bin} = file:read_file(File),
            Source = list_to_tuple(binary:split(Bin, <<"\n">>, [global])),
            Own = own_lines(beam(Ebin, M)),
            case cover:analyse(M, coverage, line) of
                {ok, Lines} ->
                    Valid = [{L, Cov} || {{_, L}, Cov} <- Lines,
                                         sets:is_element(L, Own),
                                         L =< tuple_size(Source),
                                         is_code(element(L, Source))],
                    Merged = merge(Valid),
                    Covered = length([L || {L, {C, _}} <- Merged, C > 0]),
                    Missed = [{L, element(L, Source)} || {L, {0, _}} <- Merged],
                    {M, File, Covered, length(Merged), Missed, false};
                {error, _} ->
                    {M, File, 0, 0, [], true}
            end
    end.

%% Lines that belong to the module's source. The Gleam compiler inlines some functions
%% (e.g. `bool.guard`), and the inlined code keeps the line numbers of the module it came
%% from. Those lines are dropped by keeping only lines at or after the start of the
%% enclosing function.
own_lines(Beam) ->
    {ok, {_, [{abstract_code, {raw_abstract_v1, Forms}}]}} =
        beam_lib:chunks(Beam, [abstract_code]),
    Lines = [L || {function, Anno, _, _, _} = F <- Forms,
                  Start <- [erl_anno:line(Anno)],
                  L <- collect(F), L >= Start],
    sets:from_list(Lines).

collect(T) when is_tuple(T), tuple_size(T) >= 2 ->
    Here = case erl_anno:is_anno(element(2, T)) of
               true -> [erl_anno:line(element(2, T))];
               false -> []
           end,
    Here ++ lists:append([collect(E) || E <- tuple_to_list(T)]);
collect(L) when is_list(L) -> lists:append([collect(E) || E <- L]);
collect(_) -> [].

%% cover may report a line more than once; a line is covered if any entry for it is.
merge(Entries) ->
    Map = lists:foldl(
            fun({L, {C, N}}, Acc) ->
                    maps:update_with(L, fun({C0, N0}) -> {C0 + C, N0 + N} end,
                                     {C, N}, Acc)
            end, #{}, Entries),
    lists:sort(maps:to_list(Map)).

is_code(Line) ->
    T = string:trim(Line),
    T =/= <<>> andalso binary:longest_common_prefix([<<"//">>, T]) =/= 2.

pct(_, 0) -> 100.0;
pct(C, T) -> 100 * C / T.

print_unknown(Report) ->
    [io:format("~s: coverage UNKNOWN (instrumentation or analysis failed)~n", [File])
     || {_, File, _, _, _, true} <- Report].

print_summary(Report) ->
    Known = [R || R = {_, _, _, _, _, false} <- Report],
    Unknown = [R || R = {_, _, _, _, _, true} <- Report],
    io:format("~n~-45s ~8s ~8s ~7s~n", ["module", "covered", "lines", "pct"]),
    [io:format("~-45s ~8s~n", [M, "UNKNOWN"]) || {M, _, _, _, _, true} <- Report],
    [io:format("~-45s ~8B ~8B ~6.1f%~n", [M, C, T, pct(C, T)])
     || {M, _, C, T, _, false} <- Known],
    {AC, AT} = lists:foldl(fun({_, _, C, T, _, _}, {X, Y}) -> {X + C, Y + T} end,
                           {0, 0}, Known),
    Total = case Unknown of
                [] -> "TOTAL";
                _ -> "TOTAL (known)"
            end,
    io:format("~-45s ~8B ~8B ~6.1f%~n", [Total, AC, AT, pct(AC, AT)]),
    case Unknown of
        [] -> io:format("~n");
        _ -> io:format("~B module(s) had unknown coverage~n~n", [length(Unknown)])
    end.

print_uncovered(File, Missed) ->
    io:format("~s~n", [File]),
    [io:format("  ~5B  ~s~n", [L, string:trim(S, trailing)]) || {L, S} <- Missed],
    io:format("~n").
