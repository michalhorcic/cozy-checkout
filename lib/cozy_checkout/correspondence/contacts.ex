defmodule CozyCheckout.Correspondence.Contacts do
  @moduledoc "Exact guest matching and explicit address aliases, loaded in bulk."
  import Ecto.Query
  alias CozyCheckout.{Repo, Guests}
  alias CozyCheckout.Guests.Guest
  alias CozyCheckout.Correspondence.{Contact, Threading}

  def people(%{direction: "incoming", sender: sender}), do: [sender]
  def people(%{recipients: recipients}), do: Enum.uniq_by(recipients, &normalize(&1["address"]))

  def lookup(people) do
    emails =
      people |> Enum.map(&normalize(&1["address"])) |> Enum.uniq() |> Enum.reject(&(&1 == ""))

    exact =
      Repo.all(
        from g in Guest,
          where: is_nil(g.deleted_at) and fragment("lower(?)", g.email) in ^emails,
          select: {fragment("lower(?)", g.email), %{id: g.id, name: g.name}}
      )
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {email, guests} -> {email, if(length(guests) == 1, do: hd(guests))} end)

    aliases =
      Repo.all(
        from c in Contact,
          join: g in Guest,
          on: g.id == c.guest_id,
          where: c.email in ^emails and is_nil(g.deleted_at),
          select: {c.email, %{id: g.id, name: g.name}}
      )
      |> Map.new()

    Map.merge(exact, aliases)
  end

  def label(person, contacts) do
    case contacts[normalize(person["address"])] do
      %{name: name} ->
        name

      _ ->
        if person["name"] in [nil, ""], do: person["address"] || "Neuvedeno", else: person["name"]
    end
  end

  def link(email, guest_id) do
    Repo.transact(fn ->
      Threading.lock!()
      guest = Repo.one(from g in Guest, where: g.id == ^guest_id and is_nil(g.deleted_at))

      if guest && valid?(email) do
        %Contact{email: normalize(email), guest_id: guest.id}
        |> Repo.insert(
          on_conflict: {:replace, [:guest_id, :updated_at]},
          conflict_target: [:email]
        )
      else
        {:error, :unavailable}
      end
    end)
  end

  def create(email, attrs) do
    Repo.transact(fn ->
      Threading.lock!()

      case lookup([%{"address" => email}])[normalize(email)] do
        %{id: id} ->
          link(email, id)

        _ ->
          with true <- valid?(email),
               {:ok, guest} <- Guests.create_guest(Map.put(attrs, "email", normalize(email))) do
            link(email, guest.id)
          else
            false -> {:error, :invalid_email}
            error -> error
          end
      end
    end)
  end

  def normalize(email), do: email |> to_string() |> String.trim() |> String.downcase()
  defp valid?(email), do: Regex.match?(~r/\A[^\s<>@,;]+@[^\s<>@,;]+\z/u, normalize(email))
end
