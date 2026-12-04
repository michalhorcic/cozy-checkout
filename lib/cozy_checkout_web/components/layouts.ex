defmodule CozyCheckoutWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use CozyCheckoutWeb, :html

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc """
  Renders your app layout.

  This function is typically invoked from every template,
  and it often contains your application menu, sidebar,
  or similar.

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://hexdocs.pm/phoenix/scopes.html)"

  attr :content_class, :string, default: "mx-auto max-w-2xl space-y-4"
  attr :main_class, :string, default: "px-4 py-20 sm:px-6 lg:px-8"
  attr :show_header, :boolean, default: false
  attr :flash_info_class, :string, default: nil
  attr :food_section, :atom, default: nil
  attr :food_context, :map, default: %{}

  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <.admin_header :if={@show_header} />

    <div
      :if={@food_section}
      id="food-layout"
      class="food-layout min-h-screen bg-secondary-50 text-primary-500 lg:flex"
    >
      <aside
        id="food-sidebar"
        class="hidden h-dvh w-56 shrink-0 overflow-y-auto border-r border-secondary-200 bg-white lg:sticky lg:top-0 lg:block print:hidden"
      >
        <.food_navigation id="food-desktop" active={@food_section} context={@food_context} />
      </aside>
      <div class="min-w-0 flex-1">
        <details
          id="food-mobile-navigation"
          phx-mounted={JS.ignore_attributes("open")}
          class="sticky top-0 z-40 border-b border-secondary-200 bg-white lg:hidden print:hidden"
          phx-window-keydown={JS.remove_attribute("open", to: "#food-mobile-navigation")}
          phx-key="Escape"
        >
          <summary class="flex cursor-pointer list-none items-center justify-between gap-3 px-4 py-4 text-sm font-semibold">
            <span class="flex items-center gap-3"><img
              src={~p"/images/cozy-knot.svg"}
              alt=""
              width="28"
              height="28"
            /><span>Stravování</span><.icon name="hero-bars-3" class="h-5 w-5 text-primary-400" /></span>
            <span class="text-tertiary-600">{food_label(@food_section)}</span>
          </summary>
          <div class="max-h-[75dvh] overflow-y-auto">
            <.food_navigation id="food-mobile" active={@food_section} context={@food_context} />
          </div>
        </details>
        <main id="food-main" class="mx-auto w-full max-w-7xl px-4 py-6 sm:px-6 lg:px-8 lg:py-8">
          <nav
            aria-label="Drobečková navigace"
            class="mb-6 flex flex-wrap items-center gap-2 text-xs text-primary-400 print:hidden"
          >
            <.link navigate={~p"/admin"} class="text-tertiary-600 hover:underline">Administrace</.link>
            <span aria-hidden="true">/</span><.link
              navigate={CozyCheckoutWeb.FoodNavigation.path(:planner, @food_context)}
              class="text-tertiary-600 hover:underline"
            >Stravování</.link>
            <span aria-hidden="true">/</span><span aria-current="page">{food_label(@food_section)}</span>
          </nav>
          {render_slot(@inner_block)}
        </main>
      </div>
    </div>
    <main :if={is_nil(@food_section)} class={@main_class}>
      <div class={@content_class}>{render_slot(@inner_block)}</div>
    </main>

    <.flash_group flash={@flash} info_class={@flash_info_class} />
    """
  end

  attr :id, :string, required: true
  attr :active, :atom, required: true
  attr :context, :map, required: true

  defp food_navigation(assigns) do
    assigns =
      assign(assigns, :groups, [
        {"Provoz",
         [
           {:planner, "Plán jídel", "hero-calendar-days"},
           {:freezer, "Mrazák", "hero-archive-box"},
           {:shopping, "Nákup", "hero-shopping-cart"},
           {:costs, "Nákupy a ceny", "hero-receipt-percent"}
         ]},
        {"Knihovna",
         [
           {:variants, "Varianty menu", "hero-rectangle-stack"},
           {:recipes, "Recepty", "hero-book-open"},
           {:ingredients, "Suroviny", "hero-beaker"}
         ]},
        {"Nástroje",
         [
           {:settings, "Nastavení porcí", "hero-adjustments-horizontal"}
         ]}
      ])

    ~H"""
    <nav id={@id} aria-label="Stravování" class="p-4">
      <.link
        navigate={CozyCheckoutWeb.FoodNavigation.path(:planner, @context)}
        class="mb-6 hidden items-center gap-3 px-2 py-2 font-bold text-primary-500 lg:flex"
      >
        <img src={~p"/images/cozy-knot.svg"} alt="" width="28" height="28" class="shrink-0" />
        <span><span class="block text-sm">Cozy Checkout</span><span class="block text-xs font-normal text-primary-400">Stravování</span></span>
      </.link>
      <details
        id={@id <> "-areas"}
        phx-mounted={JS.ignore_attributes("open")}
        class="mb-5 rounded-lg border border-secondary-200 print:hidden"
      >
        <summary class="cursor-pointer px-3 py-2 text-xs font-semibold text-primary-400">
          Přejít do jiné oblasti
        </summary>
        <.admin_navigation id={@id <> "-admin"} path="/admin/meal-planner" compact />
      </details>
      <div :for={{label, entries} <- @groups} class="mb-5">
        <p class="mb-2 px-3 text-[11px] font-semibold uppercase tracking-wider text-primary-400">
          {label}
        </p>
        <.link
          :for={{section, title, icon} <- entries}
          id={"#{@id}-#{section}"}
          navigate={CozyCheckoutWeb.FoodNavigation.path(section, @context)}
          phx-click={JS.remove_attribute("open", to: "#food-mobile-navigation")}
          aria-current={@active == section && "page"}
          class={[
            "mb-1 flex items-center gap-3 rounded-lg px-3 py-2.5 text-sm transition focus-visible:outline-2 focus-visible:outline-tertiary-500",
            if(@active == section,
              do: "bg-tertiary-100 font-semibold text-tertiary-800",
              else: "text-primary-500 hover:bg-secondary-50"
            )
          ]}
        >
          <.icon name={icon} class="h-4 w-4 shrink-0" />{title}
        </.link>
      </div>
      <.link
        navigate={~p"/admin"}
        class="mt-4 flex items-center gap-2 border-t border-secondary-200 px-3 pt-5 text-xs text-tertiary-600 hover:underline"
      >
        <.icon name="hero-arrow-left" class="h-4 w-4" />Zpět do administrace
      </.link>
    </nav>
    """
  end

  defp food_label(section),
    do:
      %{
        planner: "Plán jídel",
        freezer: "Mrazák",
        shopping: "Nákup",
        costs: "Nákupy a ceny",
        cost_reports: "Náklady kuchyně",
        variants: "Varianty menu",
        recipes: "Recepty",
        ingredients: "Suroviny",
        settings: "Nastavení porcí"
      }[section]

  @doc "Renders the shared internal header around authenticated admin pages."
  def admin(assigns) do
    assigns =
      assign(
        assigns,
        :billing_section,
        CozyCheckoutWeb.BillingNavigation.section(assigns.admin_path)
      )

    ~H"""
    <div id="admin-shell" class="min-h-screen bg-secondary-50 lg:flex">
      <aside
        id="admin-sidebar"
        class="hidden h-dvh w-60 shrink-0 overflow-y-auto border-r border-secondary-200 bg-white lg:sticky lg:top-0 lg:block print:hidden"
      >
        <.link id="admin-sidebar-brand" navigate={~p"/admin"} class="sidebar-brand">
          <img src={~p"/images/cozy-knot.svg"} width="36" height="36" alt="" />
          <span>cozy<br />checkout</span>
        </.link>
        <p
          :if={!@billing_section}
          class="px-6 py-6 text-xs font-semibold uppercase tracking-wider text-primary-400"
        >
          Administrace
        </p>
        <.admin_navigation :if={!@billing_section} id="admin-desktop" path={@admin_path} />
        <.billing_navigation
          :if={@billing_section}
          id="billing-desktop"
          path={@admin_path}
          active={@billing_section}
        />
      </aside>
      <div id="admin-workspace" class="min-w-0 flex-1">
        <.admin_header title={admin_title(@admin_path)} />
        <details
          id="admin-mobile-navigation"
          phx-mounted={JS.ignore_attributes("open")}
          class="border-b border-secondary-200 bg-white lg:hidden print:hidden"
          phx-window-keydown={JS.remove_attribute("open", to: "#admin-mobile-navigation")}
          phx-key="Escape"
        >
          <summary class="flex cursor-pointer items-center gap-2 px-4 py-3 text-sm font-semibold text-primary-500">
            <.icon name="hero-bars-3" class="h-5 w-5" />
            {if @billing_section,
              do: "Doklady · #{CozyCheckoutWeb.BillingNavigation.label(@admin_path)}",
              else: "Navigace administrace"}
          </summary>
          <.admin_navigation :if={!@billing_section} id="admin-mobile" path={@admin_path} />
          <.billing_navigation
            :if={@billing_section}
            id="billing-mobile"
            path={@admin_path}
            active={@billing_section}
          />
        </details>
        <nav
          :if={@billing_section}
          id="billing-breadcrumbs"
          aria-label="Drobečková navigace"
          class="mx-auto flex max-w-7xl flex-wrap items-center gap-2 px-4 pt-6 text-xs text-primary-400 sm:px-6 lg:px-8 print:hidden"
        >
          <.link navigate={~p"/admin"} class="text-tertiary-600 hover:underline">Administrace</.link>
          <span aria-hidden="true">/</span>
          <.link navigate={~p"/admin/billing"} class="text-tertiary-600 hover:underline">Doklady</.link>
          <span aria-hidden="true">/</span>
          <span aria-current="page">{CozyCheckoutWeb.BillingNavigation.label(@admin_path)}</span>
        </nav>
        {@inner_content}
      </div>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :path, :string, required: true
  attr :active, :atom, required: true

  defp billing_navigation(assigns) do
    assigns = assign(assigns, :groups, CozyCheckoutWeb.BillingNavigation.groups())

    ~H"""
    <nav id={@id} aria-label="Doklady" class="p-4">
      <.link
        navigate={~p"/admin/billing"}
        class="mb-6 hidden items-center gap-3 px-2 py-2 font-bold text-primary-500 lg:flex"
      >
        <img src={~p"/images/cozy-knot.svg"} alt="" width="28" height="28" class="shrink-0" />
        <span><span class="block text-sm">Cozy Checkout</span><span class="block text-xs font-normal text-primary-400">Doklady</span></span>
      </.link>
      <details
        id={@id <> "-areas"}
        phx-mounted={JS.ignore_attributes("open")}
        class="mb-5 rounded-lg border border-secondary-200"
      >
        <summary class="cursor-pointer px-3 py-2 text-xs font-semibold text-primary-400">
          Přejít do jiné oblasti
        </summary>
        <.admin_navigation id={@id <> "-admin"} path={@path} compact />
      </details>
      <div :for={{label, entries} <- @groups} class="mb-5">
        <p class="mb-2 px-3 text-[11px] font-semibold uppercase tracking-wider text-primary-400">
          {label}
        </p>
        <.link
          :for={{section, title, path, icon} <- entries}
          id={"#{@id}-#{section}"}
          navigate={path}
          phx-click={JS.remove_attribute("open", to: "#admin-mobile-navigation")}
          aria-current={@active == section && "page"}
          class={[
            "mb-1 flex min-h-11 items-center gap-3 rounded-lg px-3 py-2.5 text-sm transition focus-visible:outline-2 focus-visible:outline-tertiary-500",
            if(@active == section,
              do: "bg-tertiary-100 font-semibold text-tertiary-800",
              else: "text-primary-500 hover:bg-secondary-50"
            )
          ]}
        ><.icon name={icon} class="h-4 w-4 shrink-0" />{title}</.link>
      </div>
      <.link
        navigate={~p"/admin"}
        class="mt-4 flex items-center gap-2 border-t border-secondary-200 px-3 pt-5 text-xs text-tertiary-600 hover:underline"
      >
        <.icon name="hero-arrow-left" class="h-4 w-4" />Zpět do administrace
      </.link>
    </nav>
    """
  end

  attr :id, :string, required: true
  attr :path, :string, required: true
  attr :compact, :boolean, default: false

  def admin_navigation(assigns) do
    assigns =
      assigns
      |> assign(
        :primary,
        Enum.reject(CozyCheckoutWeb.AdminNavigation.primary(), fn {_, path, _} ->
          assigns.compact && path == "/admin"
        end)
      )
      |> assign(:groups, CozyCheckoutWeb.AdminNavigation.groups())
      |> assign(:secondary_path, CozyCheckoutWeb.AdminNavigation.secondary_path(assigns.path))

    ~H"""
    <nav id={@id} aria-label="Hlavní administrace" class="space-y-1 px-3 pb-4">
      <.link
        :for={{label, path, icon} <- @primary}
        navigate={path}
        aria-current={!@compact && CozyCheckoutWeb.AdminNavigation.active?(@path, path) && "page"}
        phx-click={JS.remove_attribute("open", to: "#admin-mobile-navigation")}
        class={[
          "flex min-h-11 items-center gap-3 rounded-lg px-3 py-2.5 text-sm transition-colors focus-visible:outline-2 focus-visible:outline-tertiary-500",
          if(CozyCheckoutWeb.AdminNavigation.active?(@path, path),
            do: "bg-tertiary-100 font-semibold text-tertiary-800",
            else: "text-primary-500 hover:bg-secondary-50"
          )
        ]}
      >
        <.icon name={icon} class="h-5 w-5 shrink-0" />{label}
      </.link>
      <details
        id={@id <> "-more"}
        phx-mounted={JS.ignore_attributes("open")}
        open={!is_nil(@secondary_path)}
        class="border-t border-secondary-200 pt-2 mt-4"
      >
        <summary class="cursor-pointer rounded-lg px-3 py-3 text-sm font-semibold text-primary-500 hover:bg-secondary-50">
          Další agenda
        </summary>
        <div :for={{label, entries} <- @groups} class="mt-4">
          <h3 class="mx-3 mb-2 cursor-default border-b border-secondary-200 pb-2 text-xs font-bold uppercase tracking-wider text-primary-500">
            {label}
          </h3>
          <.link
            :for={{title, path} <- entries}
            navigate={path}
            aria-current={@secondary_path == path && "page"}
            class={[
              "ml-3 block rounded-lg px-3 py-2 text-sm hover:bg-secondary-50 focus-visible:outline-2 focus-visible:outline-tertiary-500",
              @secondary_path == path && "font-semibold text-tertiary-700",
              @secondary_path != path && "text-primary-400"
            ]}
          >{title}</.link>
        </div>
      </details>
      <details
        id={@id <> "-system"}
        phx-mounted={JS.ignore_attributes("open")}
        class="mt-5 border-t border-secondary-200 pt-2"
      >
        <summary class="cursor-pointer px-3 py-3 text-xs text-primary-400">Systém</summary>
        <.link href="/admin/system" class="block px-3 py-2 text-sm text-primary-400 hover:underline">Diagnostika</.link>
        <.link
          href="/admin/system?page=oban"
          class="block px-3 py-2 text-sm text-primary-400 hover:underline"
        >Fronta úloh</.link>
      </details>
      <div class="mx-3 mt-5 flex flex-wrap items-center gap-2 border-t border-secondary-200 pt-4 text-primary-400">
        <h3 class="text-xs font-semibold">Skladová evidence</h3>
        <span class="rounded-full bg-secondary-100 px-2 py-0.5 text-[10px]">Nyní se nepoužívá</span>
      </div>
    </nav>
    """
  end

  def admin_controls(assigns) do
    ~H"""
    <div class="admin-controls flex flex-wrap items-center gap-2 print:hidden">
      <.theme_toggle id="admin-design-switcher" />
      <.link
        :if={CozyCheckout.Adventure.enabled?()}
        id="admin-adventure-entry"
        navigate={~p"/admin/adventure"}
        title="Do hry Cozy Adventure"
        class="inline-flex min-h-11 items-center gap-2 rounded-lg px-3 text-sm text-primary-400 hover:bg-secondary-50 focus-visible:outline-2 focus-visible:outline-tertiary-500"
      >
        <.icon name="hero-sparkles" class="h-4 w-4" /><span class="admin-control-label">Do hry</span>
      </.link>
      <.link
        navigate={~p"/pos"}
        class="inline-flex min-h-11 items-center gap-2 rounded-lg px-3 text-sm text-primary-400 hover:bg-secondary-50 focus-visible:outline-2 focus-visible:outline-tertiary-500"
      >
        <.icon name="hero-arrow-top-right-on-square" class="h-4 w-4" /><span class="admin-control-label">Pokladna</span>
      </.link>
      <form action={~p"/admin/logout"} method="post">
        <input type="hidden" name="_csrf_token" value={Phoenix.Controller.get_csrf_token()} />
        <button
          type="submit"
          class="inline-flex min-h-11 items-center gap-2 rounded-lg px-3 text-sm text-primary-400 hover:bg-secondary-50 focus-visible:outline-2 focus-visible:outline-tertiary-500"
        ><.icon name="hero-lock-closed" class="h-4 w-4" /><span class="admin-control-label">Zamknout</span></button>
      </form>
    </div>
    """
  end

  defp admin_title(path) when path in ["/admin", "/admin/"], do: "Přehled provozu"

  defp admin_title(path) do
    case Enum.find(CozyCheckoutWeb.AdminNavigation.primary(), fn {_, target, _} ->
           CozyCheckoutWeb.AdminNavigation.active?(path, target)
         end) do
      {label, _, _} -> label
      nil -> "Administrace"
    end
  end

  attr :title, :string, default: "Administrace"

  def admin_header(assigns) do
    ~H"""
    <header
      id="admin-brand-header"
      class="brand-header border-b border-secondary-200 bg-white px-4 py-0.5 sm:px-6 lg:px-8 print:hidden"
    >
      <div class="brand-header-inner mx-auto flex max-w-7xl items-center justify-between gap-3">
        <.link
          navigate={~p"/admin"}
          class="brand-identity inline-flex min-h-11 items-center gap-3 rounded-lg focus-visible:outline-2 focus-visible:outline-tertiary-500"
          aria-label="Cozy Checkout — administrace"
        >
          <img src={~p"/images/cozy-knot.svg"} alt="" width="24" height="24" class="shrink-0" />
          <span>
            <span class="brand-house">Jindřichův dům</span>
            <span class="brand-app text-sm font-semibold text-primary-500">Cozy Checkout</span>
            <span class="brand-section">{@title}</span>
          </span>
        </.link>
        <.admin_controls />
      </div>
    </header>
    """
  end

  @doc """
  Renders the POS layout for touch-friendly interface.

  This layout is minimal and optimized for tablet/touch devices.

  ## Examples

      <Layouts.pos page_title={@page_title}>
        <h1>Content</h1>
      </Layouts.pos>

  """
  attr :page_title, :string, required: true
  slot :inner_block, required: true

  def pos(assigns) do
    ~H"""
    <header id="pos-brand-header" class="pos-brand-header print:hidden">
      <div class="pos-brand-inner">
        <span class="pos-brand-house">Jindřichův dům</span>
        <div class="flex shrink-0 items-center gap-2">
          <.theme_toggle id="pos-design-switcher" />
          <.link
            id="pos-admin-link"
            href={~p"/admin"}
            aria-label="Otevřít správu pomocí PINu"
            title="Správa"
            class="inline-flex min-h-11 items-center justify-center gap-2 rounded-lg border border-current/20 px-3 text-sm font-semibold transition-colors hover:bg-primary-400/10 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-current"
          >
            <.icon name="hero-lock-closed" class="h-5 w-5" />
            <span class="hidden sm:inline">Správa</span>
          </.link>
        </div>
      </div>
    </header>
    {render_slot(@inner_block)}
    """
  end

  @doc "A personal sign-off shown only after a POS payment has been recorded."
  def pos_thanks(assigns) do
    ~H"""
    <div class="mb-5 text-center" data-pos-thanks>
      <p class="text-base text-primary-500">Děkujeme a užijte si pobyt u nás.</p>
      <p class="mt-1 text-sm text-primary-400">Michal a Lucka · Jindřichův dům</p>
    </div>
    """
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"
  attr :info_class, :string, default: nil

  def flash_group(assigns) do
    ~H"""
    <div
      id={@id}
      aria-live="polite"
      class="pointer-events-none fixed right-4 top-4 z-50 flex w-[calc(100%-2rem)] max-w-sm flex-col gap-3"
    >
      <.flash kind={:success} flash={@flash} />
      <.flash kind={:info} flash={@flash} info_class={@info_class} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        phx-disconnected={show(".phx-client-error #client-error") |> JS.remove_attribute("hidden")}
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        phx-disconnected={show(".phx-server-error #server-error") |> JS.remove_attribute("hidden")}
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc "Switches the visual design locally, without changing application data."
  attr :id, :string, required: true

  def theme_toggle(assigns) do
    ~H"""
    <div
      id={@id}
      class="design-switcher"
      role="group"
      aria-label="Barevný design"
      phx-hook="DesignSwitcher"
    >
      <button
        type="button"
        data-design-theme="light"
        aria-pressed="false"
        title="Původní šalvějový design"
      >Původní</button>
      <button
        type="button"
        data-design-theme="noir"
        aria-pressed="true"
        title="Cozy Noir: světlé plochy a uhlová navigace"
      >Cozy Noir</button>
    </div>
    """
  end
end
