"use client";

import { useEffect, useMemo, useState } from "react";

type Category = {
  id: string;
  name: string;
  display_order: number;
};

type Product = {
  id: string;
  name: string;
  category_id: string;
  price: number;
  image: string | null;
  active: boolean;
  category: Category | null;
};

type CartItem = {
  product: Product;
  quantity: number;
  option: string | null;
};

type Location = {
  id: string;
  name: string;
};

type Customer = {
  id: string;
  name: string;
  phone: string;
  email: string | null;
};
type SaleHistoryItem = { id: string; order_number: number; total: number; status: string; payment_method: string; created_at: string; customers?: { name: string } | null };

export default function POSPage() {
  const [products, setProducts] = useState<Product[]>([]);
  const [categories, setCategories] = useState<Category[]>([]);
  const [locations, setLocations] = useState<Location[]>([]);

  const [selectedLocation, setSelectedLocation] = useState("");

  const [selectedCategory, setSelectedCategory] =
    useState<string>("all");
  const [productSearch, setProductSearch] = useState("");

  const [cart, setCart] = useState<CartItem[]>([]);

  const [paymentMethod, setPaymentMethod] =
    useState<"efectivo" | "tarjeta" | "transferencia">("efectivo");

  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");

  const [customer, setCustomer] = useState<Customer | null>(null);

  const [showCustomerModal, setShowCustomerModal] =
    useState(false);

  const [customerSearch, setCustomerSearch] =
    useState("");

  const [customers, setCustomers] = useState<Customer[]>([]);

  const [showCreateCustomer, setShowCreateCustomer] =
    useState(false);

  const [newCustomerName, setNewCustomerName] =
    useState("");

  const [newCustomerPhone, setNewCustomerPhone] =
    useState("");

  const [newCustomerEmail, setNewCustomerEmail] =
    useState("");

  const [creatingCustomer, setCreatingCustomer] =
    useState(false);

  const [charging, setCharging] = useState(false);

  const [successMessage, setSuccessMessage] =
    useState("");
  const [lastSale, setLastSale] = useState<{ orderNumber: number; total: number } | null>(null);
  const [transactionKey, setTransactionKey] = useState("");
  const [transactionState, setTransactionState] = useState<"ready" | "pending" | "reconciliation_required">("ready");
  const [salesHistory, setSalesHistory] = useState<SaleHistoryItem[]>([]);
  const [showSalesHistory, setShowSalesHistory] = useState(false);
  const [historyLoading, setHistoryLoading] = useState(false);
  const [draftRestored, setDraftRestored] = useState(false);

  async function loadProducts() {
    try {
      setLoading(true);
      setError("");

      const response = await fetch(
        "/api/admin/products",
        {
          cache: "no-store",
        }
      );

      const data = await response.json();

      if (!response.ok) {
        throw new Error(
          data.error ||
            "No se pudieron cargar los productos"
        );
      }

      const loadedProducts: Product[] = Array.isArray(data)
        ? data
        : data.products || [];

      setProducts(loadedProducts);

      const categoryMap = new Map<string, Category>();

      for (const product of loadedProducts) {
        if (product.category) {
          categoryMap.set(
            product.category.id,
            product.category
          );
        }
      }

      setCategories(
        Array.from(categoryMap.values()).sort(
          (a, b) =>
            a.display_order - b.display_order
        )
      );
    } catch (err) {
      setError(
        err instanceof Error
          ? err.message
          : "Error cargando productos"
      );
    } finally {
      setLoading(false);
    }
  }

  async function loadLocations() {
    const response = await fetch("/api/admin/locations", {
      cache: "no-store",
    });
    const data = await response.json();

    if (!response.ok) {
      throw new Error(data.error || "No se pudieron cargar los locales");
    }

    const availableLocations: Location[] = Array.isArray(data) ? data : [];
    setLocations(availableLocations);
    setSelectedLocation((currentLocationId) =>
      availableLocations.some((location) => location.id === currentLocationId)
        ? currentLocationId
        : availableLocations[0]?.id || ""
    );
  }

  useEffect(() => {
    const storedKey = window.localStorage.getItem("hanami-pos-transaction-key") || crypto.randomUUID();
    window.localStorage.setItem("hanami-pos-transaction-key", storedKey);
    const timer = window.setTimeout(() => {
      setTransactionKey(storedKey);
      const draft = window.localStorage.getItem("hanami-pos-draft");
      if (draft) {
        try {
          const parsed = JSON.parse(draft) as { cart?: CartItem[]; locationId?: string; paymentMethod?: "efectivo" | "tarjeta" | "transferencia" };
          if (Array.isArray(parsed.cart)) setCart(parsed.cart);
          if (parsed.locationId) setSelectedLocation(parsed.locationId);
          if (parsed.paymentMethod) setPaymentMethod(parsed.paymentMethod);
        } catch { window.localStorage.removeItem("hanami-pos-draft"); }
      }
      setDraftRestored(true);
      void loadProducts();
      void loadLocations().catch((error) => {
        console.error(error);
        setError(
          error instanceof Error
            ? error.message
            : "No se pudieron cargar los locales"
        );
      });
    }, 0);

    return () => window.clearTimeout(timer);
  }, []);

  useEffect(() => {
    if (draftRestored) window.localStorage.setItem("hanami-pos-draft", JSON.stringify({ cart, locationId: selectedLocation, paymentMethod }));
  }, [cart, selectedLocation, paymentMethod, draftRestored]);

  const filteredProducts = useMemo(() => {
    let result = products.filter(
      (product) => product.active
    );

    if (selectedCategory !== "all") {
      result = result.filter(
        (product) =>
          product.category_id === selectedCategory
      );
    }

    if (productSearch.trim()) {
      const query = productSearch.trim().toLocaleLowerCase();
      result = result.filter((product) => product.name.toLocaleLowerCase().includes(query));
    }

    return result;
  }, [
    products,
    selectedCategory,
    productSearch,
  ]);

  const total = useMemo(() => {
    return cart.reduce(
      (sum, item) =>
        sum +
        item.product.price * item.quantity,
      0
    );
  }, [cart]);

  function addToCart(product: Product) {
    setSuccessMessage("");

    setCart((currentCart) => {
      const existing = currentCart.find(
        (item) =>
          item.product.id === product.id
      );

      if (existing) {
        return currentCart.map((item) =>
          item.product.id === product.id
            ? {
                ...item,
                quantity:
                  item.quantity + 1,
              }
            : item
        );
      }

      return [
        ...currentCart,
        {
          product,
          quantity: 1,
          option: null,
        },
      ];
    });
  }

  function increaseQuantity(productId: string) {
    setCart((currentCart) =>
      currentCart.map((item) =>
        item.product.id === productId
          ? {
              ...item,
              quantity:
                item.quantity + 1,
            }
          : item
      )
    );
  }

  function decreaseQuantity(productId: string) {
    setCart((currentCart) =>
      currentCart
        .map((item) =>
          item.product.id === productId
            ? {
                ...item,
                quantity:
                  item.quantity - 1,
              }
            : item
        )
        .filter(
          (item) => item.quantity > 0
        )
    );
  }

  function removeFromCart(productId: string) {
    setCart((currentCart) =>
      currentCart.filter(
        (item) =>
          item.product.id !== productId
      )
    );
  }

  function clearCart() {
    setCart([]);
    setCustomer(null);
    setSuccessMessage("");
    window.localStorage.removeItem("hanami-pos-draft");
  }

  async function searchCustomers() {
    if (!customerSearch.trim()) {
      setCustomers([]);
      return;
    }

    try {
      setError("");

      const response = await fetch(
        `/api/admin/customers?search=${encodeURIComponent(
          customerSearch.trim()
        )}`,
        {
          cache: "no-store",
        }
      );

      const data = await response.json();

      if (!response.ok) {
        throw new Error(
          data.error ||
            "No se pudieron buscar clientes"
        );
      }

      setCustomers(data.customers || []);
    } catch (err) {
      setError(
        err instanceof Error
          ? err.message
          : "Error buscando clientes"
      );
    }
  }

  async function createCustomer() {
    if (!newCustomerName.trim()) {
      setError(
        "El nombre del cliente es obligatorio"
      );
      return;
    }

    if (!newCustomerPhone.trim()) {
      setError(
        "El teléfono del cliente es obligatorio"
      );
      return;
    }

    try {
      setCreatingCustomer(true);
      setError("");

      const response = await fetch(
        "/api/admin/customers",
        {
          method: "POST",
          headers: {
            "Content-Type":
              "application/json",
          },
          body: JSON.stringify({
            name: newCustomerName.trim(),
            phone: newCustomerPhone.trim(),
            email:
              newCustomerEmail.trim() ||
              null,
          }),
        }
      );

      const data = await response.json();

      if (!response.ok) {
        throw new Error(
          data.error ||
            "No se pudo crear el cliente"
        );
      }

      setCustomer(data.customer);

      setNewCustomerName("");
      setNewCustomerPhone("");
      setNewCustomerEmail("");

      setShowCreateCustomer(false);
      setShowCustomerModal(false);
    } catch (err) {
      setError(
        err instanceof Error
          ? err.message
          : "Error creando cliente"
      );
    } finally {
      setCreatingCustomer(false);
    }
  }

  async function chargeSale() {
    if (cart.length === 0 || !transactionKey) {
      setError("El carrito está vacío");
      return;
    }

    try {
      setCharging(true);
      setTransactionState("pending");
      setError("");
      setSuccessMessage("");

      const response = await fetch(
        "/api/admin/pos",
        {
          method: "POST",
          headers: {
            "Content-Type":
              "application/json",
          },
          body: JSON.stringify({
            cart,
            paymentMethod,
            locationId: selectedLocation,
            customerId: customer?.id || null,
            idempotencyKey: transactionKey,
          }),
        }
      );

      const data = await response.json();

      if (!response.ok) {
        throw new Error(
          data.error ||
            "No se pudo completar la venta"
        );
      }

      setSuccessMessage(
        `Venta #${data.orderNumber} completada — $${data.total.toLocaleString(
          "es-CL"
        )}`
      );
      setLastSale({ orderNumber: data.orderNumber, total: data.total });
      window.localStorage.removeItem("hanami-pos-transaction-key");
      const nextKey = crypto.randomUUID();
      window.localStorage.setItem("hanami-pos-transaction-key", nextKey);
      setTransactionKey(nextKey);
      setTransactionState("ready");

      setCart([]);
      setCustomer(null);
      window.localStorage.removeItem("hanami-pos-draft");
    } catch (err) {
      setTransactionState(err instanceof TypeError ? "reconciliation_required" : "ready");
      setError(
        err instanceof Error
          ? err.message
          : "Error procesando la venta"
      );
    } finally {
      setCharging(false);
    }
  }

  async function redeemCustomerReward() {
    if (!customer || !selectedLocation) return;
    try {
      const response = await fetch("/api/admin/pos/loyalty", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ customerId: customer.id, locationId: selectedLocation, idempotencyKey: crypto.randomUUID() }) });
      const data = await response.json().catch(() => ({}));
      if (!response.ok) throw new Error(data.error || "No se pudo canjear la recompensa.");
      setSuccessMessage(`Recompensa canjeada${data.reward ? `: ${data.reward}` : "."}`);
    } catch (err) { setError(err instanceof Error ? err.message : "No se pudo canjear la recompensa."); }
  }

  async function loadSalesHistory() {
    if (!selectedLocation) return;
    setHistoryLoading(true);
    try {
      const response = await fetch(`/api/admin/pos?locationId=${encodeURIComponent(selectedLocation)}`, { cache: "no-store" });
      if (!response.ok) throw new Error("No se pudo cargar el historial de ventas.");
      setSalesHistory(await response.json()); setShowSalesHistory(true);
    } catch (err) { setError(err instanceof Error ? err.message : "No se pudo cargar el historial de ventas."); } finally { setHistoryLoading(false); }
  }

  if (loading) {
    return (
      <main className="min-h-screen bg-white p-6">
        <p className="text-gray-500">
          Cargando POS...
        </p>
      </main>
    );
  }

  return (
    <main className="min-h-screen bg-white p-4 md:p-6">
      <div className="mx-auto max-w-[1600px]">

        {/* HEADER */}

        <div className="mb-4 flex flex-col gap-4 rounded-2xl border border-gray-200 bg-white p-4 shadow-sm md:flex-row md:items-center md:justify-between">

          <div>
            <h1 className="text-2xl font-bold text-gray-900">
              POS
            </h1>

            <p className="text-sm text-gray-500">
              Venta presencial
            </p>
          </div>

          <div className="flex flex-wrap gap-3">

            <select
              value={selectedLocation}
              onChange={(event) =>
                setSelectedLocation(
                  event.target.value
                )
              }
              className="rounded-xl border border-gray-300 bg-white px-4 py-2 text-sm font-medium text-gray-900 outline-none focus:border-black"
            >
              {locations.map(
                (location) => (
                  <option
                    key={location.id}
                    value={location.id}
                  >
                    {location.name}
                  </option>
                )
              )}
            </select>

            <button
              type="button"
              onClick={() =>
                setShowCustomerModal(true)
              }
              className="rounded-xl border border-gray-300 bg-white px-4 py-2 text-sm font-medium text-gray-900 hover:border-gray-500"
            >
              {customer
                ? `👤 ${customer.name}`
                : "👤 Sin cliente"}
            </button>

            <button type="button" onClick={loadSalesHistory} disabled={historyLoading || !selectedLocation} className="rounded-xl border border-gray-300 bg-white px-4 py-2 text-sm font-medium text-gray-900 hover:border-gray-500 disabled:opacity-50">{historyLoading ? "Cargando…" : "Ventas del local"}</button>

          </div>
        </div>

        {/* MESSAGES */}

        {error && (
          <div className="mb-4 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700">
            {error}
          </div>
        )}

        {successMessage && (
          <div className="mb-4 rounded-xl border border-green-200 bg-green-50 px-4 py-3 text-sm font-medium text-green-700">
            {successMessage}
          </div>
        )}

        {transactionState === "reconciliation_required" && (
          <div role="alert" className="mb-4 rounded-xl border border-amber-300 bg-amber-50 px-4 py-3 text-sm text-amber-900">
            No pudimos confirmar la respuesta de la venta. Conservamos el carrito y la misma operación; pulsa revisar para consultar su estado sin crear otra venta.
          </div>
        )}

        {showSalesHistory && <section className="mb-4 rounded-2xl border border-gray-200 bg-white p-4 shadow-sm"><div className="flex items-center justify-between"><h2 className="text-lg font-bold text-gray-900">Historial de ventas</h2><button type="button" onClick={() => setShowSalesHistory(false)} className="text-gray-500">Cerrar</button></div><div className="mt-3 max-h-72 divide-y overflow-y-auto">{salesHistory.length ? salesHistory.map(sale => <div key={sale.id} className="flex flex-wrap items-center justify-between gap-3 py-3 text-sm"><span className="font-semibold">#{sale.order_number} · {new Date(sale.created_at).toLocaleString("es-CL")}</span><span>{sale.customers?.name || "Sin cliente"} · {sale.payment_method} · ${sale.total.toLocaleString("es-CL")}</span><button type="button" onClick={() => window.print()} className="rounded-lg border border-gray-300 px-2 py-1 font-semibold">Reimprimir</button></div>) : <p className="py-4 text-gray-500">No hay ventas en este local.</p>}</div></section>}

        {lastSale && successMessage && (
          <div className="mb-4 flex flex-wrap items-center gap-3 rounded-xl border border-green-200 bg-green-50 px-4 py-3 text-sm text-green-800">
            <span>Venta #{lastSale.orderNumber} lista para entregar.</span>
            <button type="button" onClick={() => window.print()} className="rounded-lg border border-green-700 px-3 py-1.5 font-semibold">Imprimir comprobante</button>
            <button type="button" onClick={() => { setLastSale(null); setSuccessMessage(""); }} className="rounded-lg px-3 py-1.5 font-semibold">Nueva venta</button>
          </div>
        )}

        <div className="grid gap-4 lg:grid-cols-[1fr_400px]">

          {/* PRODUCTS */}

          <section className="rounded-2xl border border-gray-200 bg-white p-4 shadow-sm">

            <div className="mb-4 flex gap-2 overflow-x-auto pb-1">

              <button
                type="button"
                onClick={() =>
                  setSelectedCategory("all")
                }
                className={`whitespace-nowrap rounded-xl border px-4 py-2 text-sm font-medium ${
                  selectedCategory === "all"
                    ? "border-black bg-black text-white"
                    : "border-gray-200 bg-white text-gray-700 hover:border-gray-400"
                }`}
              >
                Todos
              </button>

              {categories.map(
                (category) => (
                  <button
                    key={category.id}
                    type="button"
                    onClick={() =>
                      setSelectedCategory(
                        category.id
                      )
                    }
                    className={`whitespace-nowrap rounded-xl border px-4 py-2 text-sm font-medium ${
                      selectedCategory ===
                      category.id
                        ? "border-black bg-black text-white"
                        : "border-gray-200 bg-white text-gray-700 hover:border-gray-400"
                    }`}
                  >
                    {category.name}
                  </button>
                )
              )}

            </div>

            <label className="mb-4 block text-sm font-medium text-gray-600">Buscar producto
              <input value={productSearch} onChange={(event) => setProductSearch(event.target.value)} placeholder="Nombre del producto" className="mt-2 w-full rounded-xl border border-gray-300 px-4 py-3 text-gray-900 outline-none focus:border-black" />
            </label>

            {filteredProducts.length === 0 ? (
              <div className="rounded-xl border border-dashed border-gray-300 p-10 text-center text-gray-500">
                No hay productos activos.
              </div>
            ) : (
              <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 xl:grid-cols-4">

                {filteredProducts.map(
                  (product) => (
                    <button
                      key={product.id}
                      type="button"
                      onClick={() =>
                        addToCart(product)
                      }
                      className="overflow-hidden rounded-2xl border border-gray-200 bg-white text-left transition hover:border-gray-400 hover:shadow-md active:scale-[0.98]"
                    >

                      <div className="aspect-square bg-gray-50">

                        {product.image ? (
                          <img
                            src={product.image}
                            alt={product.name}
                            className="h-full w-full object-cover"
                          />
                        ) : (
                          <div className="flex h-full items-center justify-center text-3xl">
                            🍡
                          </div>
                        )}

                      </div>

                      <div className="p-3">

                        <p className="line-clamp-2 text-sm font-semibold text-gray-900">
                          {product.name}
                        </p>

                        <p className="mt-1 text-sm font-medium text-gray-500">
                          $
                          {product.price.toLocaleString(
                            "es-CL"
                          )}
                        </p>

                      </div>

                    </button>
                  )
                )}

              </div>
            )}

          </section>

          {/* CART */}

          <aside className="flex h-fit flex-col rounded-2xl border border-gray-200 bg-white shadow-sm lg:sticky lg:top-4">

            <div className="border-b border-gray-200 p-4">

              <div className="flex items-center justify-between">

                <h2 className="text-lg font-bold text-gray-900">
                  Venta
                </h2>

                {cart.length > 0 && (
                  <button
                    type="button"
                    onClick={clearCart}
                    className="text-sm font-medium text-red-600 hover:text-red-700"
                  >
                    Vaciar
                  </button>
                )}

              </div>

              {customer && (
                <div className="mt-3 rounded-xl border border-gray-200 bg-white p-3 text-sm">
                  <p className="font-semibold text-gray-900">
                    👤 {customer.name}
                  </p>

                  <p className="text-gray-500">
                    {customer.phone}
                  </p>

                  <button type="button" onClick={redeemCustomerReward} className="mt-2 rounded-lg border border-gray-300 px-3 py-1.5 text-xs font-semibold text-gray-700 hover:border-gray-500">Canjear recompensa</button>
                </div>
              )}

            </div>

            <div className="max-h-[45vh] overflow-y-auto p-4">

              {cart.length === 0 ? (
                <div className="py-12 text-center">

                  <div className="text-4xl">
                    🛒
                  </div>

                  <p className="mt-3 font-medium text-gray-700">
                    Carrito vacío
                  </p>

                  <p className="mt-1 text-sm text-gray-400">
                    Selecciona productos para comenzar
                  </p>

                </div>
              ) : (
                <div className="space-y-3">

                  {cart.map((item) => (
                    <div
                      key={item.product.id}
                      className="rounded-xl border border-gray-200 bg-white p-3"
                    >

                      <div className="flex justify-between gap-3">

                        <div className="min-w-0">

                          <p className="font-semibold text-gray-900">
                            {item.product.name}
                          </p>

                          <p className="text-sm text-gray-500">
                            $
                            {item.product.price.toLocaleString(
                              "es-CL"
                            )}{" "}
                            c/u
                          </p>

                        </div>

                        <button
                          type="button"
                          onClick={() =>
                            removeFromCart(
                              item.product.id
                            )
                          }
                          className="text-gray-400 hover:text-red-600"
                        >
                          ×
                        </button>

                      </div>

                      <div className="mt-3 flex items-center justify-between">

                        <div className="flex items-center rounded-lg border border-gray-200">

                          <button
                            type="button"
                            onClick={() =>
                              decreaseQuantity(
                                item.product.id
                              )
                            }
                            className="px-3 py-1 text-lg text-gray-700 hover:bg-gray-50"
                          >
                            −
                          </button>

                          <span className="min-w-8 text-center text-sm font-semibold text-gray-900">
                            {item.quantity}
                          </span>

                          <button
                            type="button"
                            onClick={() =>
                              increaseQuantity(
                                item.product.id
                              )
                            }
                            className="px-3 py-1 text-lg text-gray-700 hover:bg-gray-50"
                          >
                            +
                          </button>

                        </div>

                        <p className="font-bold text-gray-900">
                          $
                          {(
                            item.product.price *
                            item.quantity
                          ).toLocaleString(
                            "es-CL"
                          )}
                        </p>

                      </div>

                    </div>
                  ))}

                </div>
              )}

            </div>

            <div className="border-t border-gray-200 p-4">

              <div className="mb-4 flex items-center justify-between">
                <span className="text-gray-500">
                  Total
                </span>

                <span className="text-2xl font-bold text-gray-900">
                  $
                  {total.toLocaleString(
                    "es-CL"
                  )}
                </span>
              </div>

              <div className="mb-4 grid grid-cols-3 gap-2">

                <button
                  type="button"
                  onClick={() =>
                    setPaymentMethod("efectivo")
                  }
                  className={`rounded-xl border px-3 py-3 text-sm font-semibold ${
                    paymentMethod ===
                    "efectivo"
                      ? "border-black bg-black text-white"
                      : "border-gray-200 bg-white text-gray-700 hover:border-gray-400"
                  }`}
                >
                  💵 Efectivo
                </button>

                <button
                  type="button"
                  onClick={() => setPaymentMethod("tarjeta")}
                  className={`rounded-xl border px-3 py-3 text-sm font-semibold ${
                    paymentMethod === "tarjeta"
                      ? "border-black bg-black text-white"
                      : "border-gray-200 bg-white text-gray-700 hover:border-gray-400"
                  }`}
                >
                  💳 Tarjeta
                </button>

                <button
                  type="button"
                  onClick={() =>
                    setPaymentMethod(
                      "transferencia"
                    )
                  }
                  className={`rounded-xl border px-3 py-3 text-sm font-semibold ${
                    paymentMethod ===
                    "transferencia"
                      ? "border-black bg-black text-white"
                      : "border-gray-200 bg-white text-gray-700 hover:border-gray-400"
                  }`}
                >
                  🏦 Transferencia
                </button>

              </div>

              <p className="mb-4 rounded-lg bg-gray-50 px-3 py-2 text-xs text-gray-500">TUU Pro 2: integración pendiente de activación y verificación del proveedor.</p>

              <button
                type="button"
                disabled={
                  cart.length === 0 ||
                  charging
                }
                onClick={chargeSale}
                className="w-full rounded-xl bg-black px-4 py-4 text-base font-bold text-white transition hover:bg-gray-800 disabled:cursor-not-allowed disabled:bg-gray-200 disabled:text-gray-400"
              >
                {charging
                  ? "Procesando..."
                  : transactionState === "reconciliation_required" ? "Revisar estado" : `Cobrar $${total.toLocaleString(
                      "es-CL"
                    )}`}
              </button>

            </div>

          </aside>

        </div>

      </div>

      {/* CUSTOMER MODAL */}

      {showCustomerModal && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/40 p-4">

          <div className="w-full max-w-lg rounded-2xl border border-gray-200 bg-white p-5 shadow-xl">

            <div className="mb-4 flex items-center justify-between">

              <h2 className="text-xl font-bold text-gray-900">
                Cliente
              </h2>

              <button
                type="button"
                onClick={() =>
                  setShowCustomerModal(false)
                }
                className="text-2xl text-gray-400 hover:text-gray-700"
              >
                ×
              </button>

            </div>

            {!showCreateCustomer ? (
              <>
                <div className="flex gap-2">

                  <input
                    value={customerSearch}
                    onChange={(event) =>
                      setCustomerSearch(
                        event.target.value
                      )
                    }
                    onKeyDown={(event) => {
                      if (
                        event.key ===
                        "Enter"
                      ) {
                        searchCustomers();
                      }
                    }}
                    placeholder="Nombre, teléfono o escanea QR de fidelización"
                    className="min-w-0 flex-1 rounded-xl border border-gray-300 bg-white px-4 py-3 text-sm text-gray-900 outline-none focus:border-black"
                  />

                  <button
                    type="button"
                    onClick={searchCustomers}
                    className="rounded-xl bg-black px-4 py-3 text-sm font-semibold text-white hover:bg-gray-800"
                  >
                    Buscar
                  </button>

                </div>

                <div className="mt-4 max-h-64 overflow-y-auto">

                  {customers.length === 0 ? (
                    <p className="py-6 text-center text-sm text-gray-400">
                      Busca un cliente existente.
                    </p>
                  ) : (
                    <div className="space-y-2">

                      {customers.map(
                        (customerItem) => (
                          <button
                            key={
                              customerItem.id
                            }
                            type="button"
                            onClick={() => {
                              setCustomer(
                                customerItem
                              );
                              setShowCustomerModal(
                                false
                              );
                            }}
                            className="w-full rounded-xl border border-gray-200 bg-white p-3 text-left hover:border-gray-400"
                          >

                            <p className="font-semibold text-gray-900">
                              {
                                customerItem.name
                              }
                            </p>

                            <p className="text-sm text-gray-500">
                              {
                                customerItem.phone
                              }
                            </p>

                          </button>
                        )
                      )}

                    </div>
                  )}

                </div>

                <div className="mt-4 border-t border-gray-200 pt-4">

                  <button
                    type="button"
                    onClick={() =>
                      setShowCreateCustomer(true)
                    }
                    className="w-full rounded-xl border border-gray-300 bg-white px-4 py-3 text-sm font-semibold text-gray-900 hover:border-gray-500"
                  >
                    + Crear nuevo cliente
                  </button>

                  <button
                    type="button"
                    onClick={() => {
                      setCustomer(null);
                      setShowCustomerModal(false);
                    }}
                    className="mt-2 w-full rounded-xl px-4 py-3 text-sm font-medium text-gray-500 hover:bg-gray-50"
                  >
                    Vender sin cliente
                  </button>

                </div>
              </>
            ) : (
              <div className="space-y-3">

                <input
                  value={newCustomerName}
                  onChange={(event) =>
                    setNewCustomerName(
                      event.target.value
                    )
                  }
                  placeholder="Nombre *"
                  className="w-full rounded-xl border border-gray-300 bg-white px-4 py-3 text-sm text-gray-900 outline-none focus:border-black"
                />

                <input
                  value={newCustomerPhone}
                  onChange={(event) =>
                    setNewCustomerPhone(
                      event.target.value
                    )
                  }
                  placeholder="Teléfono *"
                  className="w-full rounded-xl border border-gray-300 bg-white px-4 py-3 text-sm text-gray-900 outline-none focus:border-black"
                />

                <input
                  value={newCustomerEmail}
                  onChange={(event) =>
                    setNewCustomerEmail(
                      event.target.value
                    )
                  }
                  placeholder="Email (opcional)"
                  type="email"
                  className="w-full rounded-xl border border-gray-300 bg-white px-4 py-3 text-sm text-gray-900 outline-none focus:border-black"
                />

                <div className="flex gap-2 pt-2">

                  <button
                    type="button"
                    onClick={() =>
                      setShowCreateCustomer(false)
                    }
                    className="flex-1 rounded-xl border border-gray-300 bg-white px-4 py-3 text-sm font-semibold text-gray-900 hover:border-gray-500"
                  >
                    Volver
                  </button>

                  <button
                    type="button"
                    onClick={createCustomer}
                    disabled={
                      creatingCustomer
                    }
                    className="flex-1 rounded-xl bg-black px-4 py-3 text-sm font-semibold text-white hover:bg-gray-800 disabled:bg-gray-200 disabled:text-gray-400"
                  >
                    {creatingCustomer
                      ? "Creando..."
                      : "Crear cliente"}
                  </button>

                </div>

              </div>
            )}

          </div>

        </div>
      )}

    </main>
  );
}
