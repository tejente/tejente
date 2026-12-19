defmodule Tejente.Knowledge.Subscriptions.Domain.SubscriptionStore do
  @moduledoc """
  Subscriptions (ADR-012). It only narrows candidates;
  the core decides what matches.
  """
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type subscription :: Tejente.Knowledge.Subscriptions.Domain.Subscription.t()
  @type target :: map()

  @doc "The subscription, or nil."
  @callback get(Tx.reader(), id :: String.t()) :: subscription() | nil

  @doc "Subscriptions to a claim."
  @callback for_claim(Tx.reader(), claim_id :: String.t()) :: [subscription()]

  @doc "Subscriptions to an area (with or without tag)."
  @callback for_area(Tx.reader(), area :: String.t()) :: [subscription()]

  @doc "Query subscriptions whose vector reaches `min_score` (same embedding model)."
  @callback near_queries(Tx.reader(), vector :: [float()], min_score :: float()) :: [
              subscription()
            ]

  @doc "Every subscription of `recipient`, oldest first."
  @callback for_recipient(Tx.reader(), recipient :: String.t()) :: [subscription()]

  @doc "The subscription of `recipient` to the same target, whatever its vector."
  @callback find_same(Tx.reader(), recipient :: String.t(), target()) :: subscription() | nil

  @doc "Stores or replaces the subscription."
  @callback save(Tx.t(), subscription()) :: :ok

  @doc "Removes one subscription."
  @callback remove(Tx.t(), id :: String.t()) :: :ok

  @doc "Removes every subscription of `recipient` (a member who left the network); returns how many."
  @callback remove_for_recipient(Tx.t(), recipient :: String.t()) :: non_neg_integer()

  @doc "Removes every subscription past its end; returns how many."
  @callback remove_expired(Tx.t(), now :: DateTime.t()) :: non_neg_integer()
end
