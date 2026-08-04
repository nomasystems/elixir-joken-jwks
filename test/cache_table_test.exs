defmodule JokenJwks.Cache.TableTest do
  use ExUnit.Case, async: true

  alias JokenJwks.Cache.Table
  alias JokenJwks.Candidate

  test "creates a named ets table owned by the caller" do
    table = Table.new(:table_properties_source)
    assert :ets.info(table, :owner) == self()
  end

  test "replace updates retained kids and removes omitted kids" do
    table = Table.new(:table_replacement_source)

    added_kid = "added"
    removed_kid = "removed"
    updated_kid = "updated"

    assert Table.replace(table, [candidate(removed_kid, "RS256"), candidate(updated_kid, "RS256")]) ==
             :ok

    assert Table.replace(table, [candidate(updated_kid, "PS256"), candidate(added_kid, "ES256")]) ==
             :ok

    assert Table.lookup(table, removed_kid) == :not_found
    assert {:ok, [%Candidate{alg: "PS256"}]} = Table.lookup(table, updated_kid)
    assert {:ok, [%Candidate{alg: "ES256"}]} = Table.lookup(table, added_kid)

    assert Table.replace(table, []) == :ok
    assert Table.lookup(table, updated_kid) == :not_found
    assert Table.lookup(table, added_kid) == :not_found
  end

  test "lookup returns every candidate sharing a kid" do
    table = Table.new(:table_lookup_source)
    kid = "kid"
    candidates = [candidate(kid, "RS256"), candidate(kid, "PS256")]

    assert Table.replace(table, candidates) == :ok
    assert {:ok, found} = Table.lookup(table, kid)
    assert found |> Enum.map(& &1.alg) |> MapSet.new() == MapSet.new(["RS256", "PS256"])
  end

  test "lookup with a missing table name" do
    assert Table.lookup(:missing_table, "key-1") == :table_unavailable
  end

  test "clear removes all candidates" do
    table = Table.new(:table_clear_source)

    kid_first = "first"
    kid_second = "second"

    assert Table.replace(table, [candidate(kid_first, "RS256"), candidate(kid_second, "ES256")]) ==
             :ok

    assert Table.clear(table) == :ok
    assert Table.lookup(table, kid_first) == :not_found
    assert Table.lookup(table, kid_second) == :not_found
  end

  defp candidate(kid, alg) do
    %Candidate{kid: kid, alg: alg, jwk: %JOSE.JWK{}}
  end
end
