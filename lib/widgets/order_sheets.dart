import 'package:material_ui/material_ui.dart';

import '../models/catalog.dart';
import '../models/order_models.dart';
import '../services/backend_service.dart';
import '../state/store_controller.dart';

/// Opens delivery address selection & Cash-on-Delivery order confirmation sheet.
Future<void> showCheckoutSheet({
  required BuildContext context,
  required StoreController store,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _CheckoutSheet(store: store),
  );
}

class _CheckoutSheet extends StatefulWidget {
  const _CheckoutSheet({required this.store});

  final StoreController store;

  @override
  State<_CheckoutSheet> createState() => _CheckoutSheetState();
}

class _CheckoutSheetState extends State<_CheckoutSheet> {
  int? _selectedAddressId;
  bool _placing = false;
  bool _addingAddress = false;
  String? _error;

  final _formKey = GlobalKey<FormState>();
  final _labelCtrl = TextEditingController(text: 'Home');
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _line1Ctrl = TextEditingController();
  final _cityCtrl = TextEditingController();
  final _stateCtrl = TextEditingController();
  final _postalCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _nameCtrl.text = widget.store.currentUser?.fullName ?? '';
    _phoneCtrl.text = widget.store.currentUser?.phone ?? '';
    if (widget.store.addresses.isNotEmpty) {
      _selectedAddressId = widget.store.addresses.first.id;
    } else {
      _addingAddress = true;
    }
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _line1Ctrl.dispose();
    _cityCtrl.dispose();
    _stateCtrl.dispose();
    _postalCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveAddress() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _placing = true;
      _error = null;
    });
    try {
      final addr = await widget.store.addAddress(
        label: _labelCtrl.text.trim(),
        recipientName: _nameCtrl.text.trim(),
        phone: _phoneCtrl.text.trim(),
        line1: _line1Ctrl.text.trim(),
        city: _cityCtrl.text.trim(),
        state: _stateCtrl.text.trim(),
        postalCode: _postalCtrl.text.trim(),
        isDefault: widget.store.addresses.isEmpty,
      );
      if (!mounted) return;
      setState(() {
        _selectedAddressId = addr.id;
        _addingAddress = false;
      });
    } on BackendApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _placing = false);
    }
  }

  Future<void> _confirmOrder() async {
    final addrId = _selectedAddressId;
    if (addrId == null) {
      setState(() => _error = 'Please save and select a delivery address.');
      return;
    }
    setState(() {
      _placing = true;
      _error = null;
    });
    try {
      final order = await widget.store.checkoutOrder(
        addressId: addrId,
        notes: _notesCtrl.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: widget.store.theme.ink,
          content: Text(
            'Order ${order.orderNumber} confirmed · ${formatCurrencyAmount(order.totalAmount, widget.store.currency)} (Cash on Delivery).',
          ),
        ),
      );
    } on BackendApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Could not place order. Please try again.');
    } finally {
      if (mounted) setState(() => _placing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final t = store.theme;
    final cur = store.currency;
    final addresses = store.addresses;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.90,
        ),
        decoration: BoxDecoration(
          color: t.canvas,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.black12,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _addingAddress ? 'New delivery address' : 'Checkout (COD)',
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                      color: t.ink,
                    ),
                  ),
                  if (addresses.isNotEmpty)
                    TextButton(
                      onPressed: () =>
                          setState(() => _addingAddress = !_addingAddress),
                      child: Text(
                        _addingAddress ? 'Cancel' : '+ Add address',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: t.vermilion,
                        ),
                      ),
                    ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: t.vermilion.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: t.vermilion,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (_addingAddress)
                Form(
                  key: _formKey,
                  child: Column(
                    children: [
                      _field(_labelCtrl, 'Label (Home / Work)', t.subtleSurface),
                      const SizedBox(height: 10),
                      _field(_nameCtrl, 'Recipient name', t.subtleSurface),
                      const SizedBox(height: 10),
                      _field(_phoneCtrl, 'Phone', t.subtleSurface,
                          type: TextInputType.phone),
                      const SizedBox(height: 10),
                      _field(_line1Ctrl, 'Street address', t.subtleSurface),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: _field(_cityCtrl, 'City', t.subtleSurface),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _field(_stateCtrl, 'State', t.subtleSurface),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _field(_postalCtrl, 'Postal code', t.subtleSurface),
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        height: 50,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: t.ink,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                          onPressed: _placing ? null : _saveAddress,
                          child: const Text(
                            'Save address',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else ...[
                for (final addr in addresses)
                  GestureDetector(
                    onTap: () => setState(() => _selectedAddressId = addr.id),
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: t.subtleSurface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: _selectedAddressId == addr.id
                              ? t.ink
                              : Colors.transparent,
                          width: 1.5,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _selectedAddressId == addr.id
                                ? Icons.radio_button_checked_rounded
                                : Icons.radio_button_off_rounded,
                            size: 20,
                            color: t.ink,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${addr.label} · ${addr.recipientName}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: t.ink,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  addr.formattedSummary,
                                  style: TextStyle(fontSize: 12.5, color: t.muted),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: t.subtleSurface,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.payments_outlined, color: t.ink, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Payment method: Cash on Delivery',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: t.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _notesCtrl,
                  decoration: InputDecoration(
                    labelText: 'Delivery note (optional)',
                    filled: true,
                    fillColor: t.subtleSurface,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  height: 54,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: t.vermilion,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    onPressed: _placing ? null : _confirmOrder,
                    child: _placing
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            'Place COD Order  ·  ${formatCurrencyAmount(store.total, cur)}',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _field(
    TextEditingController controller,
    String label,
    Color fill, {
    TextInputType? type,
  }) {
    return TextFormField(
      controller: controller,
      keyboardType: type,
      decoration: InputDecoration(
        labelText: label,
        filled: true,
        fillColor: fill,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
      ),
      validator: (v) =>
          (v ?? '').trim().isEmpty ? '$label is required.' : null,
    );
  }
}

/// Opens the authenticated customer's order history, tracking status, and cancel button.
Future<void> showOrdersSheet({
  required BuildContext context,
  required StoreController store,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _OrdersSheet(store: store),
  );
}

class _OrdersSheet extends StatelessWidget {
  const _OrdersSheet({required this.store});

  final StoreController store;

  Color _statusColor(String status) {
    switch (status) {
      case 'delivered':
        return const Color(0xFF156235);
      case 'cancelled':
      case 'returned':
      case 'refunded':
        return const Color(0xFFB92605);
      case 'shipped':
      case 'out_for_delivery':
      case 'packed':
      case 'processing':
        return const Color(0xFF1D4ED8);
      default:
        return const Color(0xFF0B4B57);
    }
  }

  Widget _buildTrackingTimeline(OrderRecord order, Color accent, Color muted) {
    final s = order.status.toLowerCase();
    if (s == 'cancelled' || s == 'returned' || s == 'refunded') {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(
          'Order ${s.replaceAll('_', ' ')}.',
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: Color(0xFFB92605),
          ),
        ),
      );
    }
    const steps = <String>[
      'confirmed',
      'processing',
      'packed',
      'shipped',
      'out_for_delivery',
      'delivered',
    ];
    const labels = <String>[
      'Confirmed',
      'Processing',
      'Packed',
      'Shipped',
      'Out for\ndelivery',
      'Delivered',
    ];
    final currentIdx = s == 'pending' ? 0 : steps.indexOf(s);
    final activeIdx = currentIdx < 0 ? 0 : currentIdx;
    final ship = order.shipment;

    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < steps.length; i++)
                Expanded(
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Container(
                              height: 2,
                              color: i == 0
                                  ? Colors.transparent
                                  : (i <= activeIdx ? accent : Colors.black12),
                            ),
                          ),
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: i <= activeIdx ? accent : Colors.black12,
                            ),
                          ),
                          Expanded(
                            child: Container(
                              height: 2,
                              color: i == steps.length - 1
                                  ? Colors.transparent
                                  : (i < activeIdx ? accent : Colors.black12),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        labels[i],
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight:
                              i <= activeIdx ? FontWeight.w700 : FontWeight.w500,
                          color: i <= activeIdx ? accent : muted,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          if (ship != null && ship.trackingNumber.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                'Courier: ${ship.carrier} · Tracking: ${ship.trackingNumber}'
                '${ship.estimatedDeliveryAt != null ? ' · Est: ${ship.estimatedDeliveryAt!.split(' ').first}' : ''}',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF30502F),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final t = store.theme;
        final cur = store.currency;
        final orders = store.orders;

        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.86,
          ),
          decoration: BoxDecoration(
            color: t.canvas,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.black12,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 12, 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Orders (${orders.length})',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                        color: t.ink,
                      ),
                    ),
                    IconButton(
                      onPressed: () => store.loadAddressesAndOrders(),
                      icon: const Icon(Icons.refresh_rounded, size: 20),
                    ),
                  ],
                ),
              ),
              if (orders.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 32, 24, 48),
                  child: Text(
                    'No orders placed yet.',
                    style: TextStyle(color: t.muted, fontSize: 14),
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(20, 6, 20, 28),
                    itemCount: orders.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, idx) {
                      final order = orders[idx];
                      final badgeColor = _statusColor(order.status);
                      return Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: t.subtleSurface,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  order.orderNumber,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: t.ink,
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: badgeColor.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    order.status.toUpperCase(),
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: badgeColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              order.shippingSummary,
                              style: TextStyle(fontSize: 12.5, color: t.muted),
                            ),
                            _buildTrackingTimeline(
                              order,
                              const Color(0xFF30502F),
                              t.muted,
                            ),
                            const SizedBox(height: 8),
                            for (final item in order.items)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 3),
                                child: Text(
                                  '${item.quantity}× ${item.productName} (${item.size}, ${item.colour}) — ${formatCurrencyAmount(item.lineTotal, cur)}',
                                  style: TextStyle(fontSize: 13, color: t.ink),
                                ),
                              ),
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  '${order.payment?.methodLabel ?? "COD"} · ${formatCurrencyAmount(order.totalAmount, cur)}',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: t.ink,
                                  ),
                                ),
                                if (order.canCancel)
                                  TextButton(
                                    onPressed: () async {
                                      try {
                                        await store.cancelOrder(order.id);
                                      } on BackendApiException catch (e) {
                                        if (!context.mounted) return;
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            behavior: SnackBarBehavior.floating,
                                            content: Text(e.message),
                                          ),
                                        );
                                      }
                                    },
                                    child: Text(
                                      'Cancel',
                                      style: TextStyle(
                                        color: t.vermilion,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
