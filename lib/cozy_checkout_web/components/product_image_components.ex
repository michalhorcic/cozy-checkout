defmodule CozyCheckoutWeb.ProductImageComponents do
  use CozyCheckoutWeb, :html

  attr :product, :any, required: true
  attr :id, :string, required: true

  def product_illustration(assigns) do
    ~H"""
    <span
      id={@id}
      phx-hook="ProductIllustration"
      class="relative block h-20 w-20 shrink-0 rounded-lg bg-[#F6F1E7]"
      aria-hidden="true"
    >
      <span
        data-image-fallback
        class="absolute inset-0 flex items-center justify-center text-3xl text-[#788178]"
      >◇</span>
      <img
        :if={@product.image}
        src={~p"/product-images/#{@product.id}/#{@product.image.version}/thumbnail"}
        alt=""
        loading="lazy"
        data-product-image
        class="relative h-full w-full object-contain rounded-lg"
      />
    </span>
    """
  end
end
