import 'package:an_agency/features/areas/data/report_areas.dart' show bookerAreas;
import 'package:an_agency/features/customers/data/booker_shops.dart' show forgetBookerShops;
import 'package:an_agency/features/khata/data/khata_revision.dart';
import 'package:an_agency/core/data/fast_firestore.dart';
import 'package:flutter/material.dart';
import 'package:an_agency/core/ui/app_theme.dart';
import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/features/products/data/price_tiers.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

// ---------------------------------------------------------------------------
// Same design tokens used across auth_screen.dart and dashboard_screen.dart.
// Worth pulling into a shared lib/design_tokens.dart at some point instead
// of duplicating this class per file.
// ---------------------------------------------------------------------------
class _Tokens {
  static Color get navyDark => AppColors.navy;
  static Color get amber => AppColors.amber;
  static Color get bg => AppColors.bg;
  static Color get textPrimary => AppColors.text;
  static Color get textSecondary => AppColors.muted;
  static Color get border => AppColors.border;
  static Color get error => AppColors.red;

  static TextStyle display({double size = 20, Color? color, FontWeight w = FontWeight.w600}) =>
      GoogleFonts.inter(fontSize: size, fontWeight: w, color: color ?? textPrimary, height: 1.2);

  static TextStyle body({double size = 14, Color? color, FontWeight w = FontWeight.w400}) =>
      GoogleFonts.inter(fontSize: size, fontWeight: w, color: color ?? textPrimary);
}

class AddCustomerPage extends StatefulWidget {
  const AddCustomerPage({Key? key}) : super(key: key);

  @override
  State<AddCustomerPage> createState() => _AddCustomerPageState();
}

class _AddCustomerPageState extends State<AddCustomerPage> {
  final _formKey = GlobalKey<FormState>();

  // Controllers
  final TextEditingController _codeController =
  TextEditingController(text: _generateCustomerCode());
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _salesnameController = TextEditingController();
  final TextEditingController _contactController = TextEditingController();
  final TextEditingController _cnicController = TextEditingController();
  final TextEditingController _ntnController = TextEditingController();
  final TextEditingController _addressController = TextEditingController();

  // What the booker picks -> the saved type. The type sets which price the shop pays (B2B, B2R, B2C).
  static const _shopTypeLabels = {
    'Retailer (B2R)': 'Retailer',
    'Wholesaler (B2B)': 'Wholesaler',
    'Consumer (B2C)': 'Consumer',
  };
  String? _selectedCustomerType;
  String? _selectedArea;
  String? _selectedSalesman;

  List<String> _areaList = [];
  bool _isLoadingAreas = true;

  bool _isLoadingSalesmen = true;

  bool _isSubmitting = false;

  static String _generateCustomerCode() {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    return 'CUST-${timestamp.toString().substring(6)}';
  }

  @override
  void initState() {
    super.initState();
    _fetchAreasForCurrentUser();
    _fetchSalesmen();
  }

  // ==================== FETCH AREAS ====================
  Future<void> _fetchAreasForCurrentUser() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) {
        setState(() => _isLoadingAreas = false);
        return;
      }

      final sessionSnap = await companyCol('sessions')
          .doc(user.uid)
          .get();
      final username = (sessionSnap.data()?['username'] ?? '').toString().trim();

      // Allocated areas, plus the areas of the shops this booker holds (e.g. handed over to them).
      final fetchedAreas = await bookerAreas(user.uid, username: username);
      if (!mounted) return;
      setState(() {
        _areaList = fetchedAreas;
        _selectedArea = _areaList.isNotEmpty ? _areaList.first : null;
      });
    } catch (e) {
      debugPrint("Error fetching areas: $e");
    } finally {
      setState(() => _isLoadingAreas = false);
    }
  }

  // ==================== SALESMAN = LOGGED-IN BOOKER ====================
  // A shop is always registered to the booker who adds it, so the name comes from their own session
  // and can't be changed (the old dropdown listed every user in the app).
  Future<void> _fetchSalesmen() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      String name = '';
      if (user != null) {
        final snap = await companyCol('sessions').doc(user.uid).get();
        name = (snap.data()?['username'] ?? user.displayName ?? user.email ?? '').toString().trim();
      }
      if (!mounted) return;
      setState(() {
        _selectedSalesman = name.isEmpty ? null : name;
        _salesnameController.text = name;
        _isLoadingSalesmen = false;
      });
    } catch (e) {
      debugPrint("Error loading salesman name: $e");
      if (mounted) setState(() => _isLoadingSalesmen = false);
    }
  }

  // ==================== SUBMIT CUSTOMER FORM ====================
  Future<void> _submitForm() async {
    if (!_formKey.currentState!.validate()) return;

    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      _showSnack('Please log in first', error: true);
      return;
    }

    setState(() => _isSubmitting = true);

    final newCustomer = {
      'code': _codeController.text,
      'name': _nameController.text.trim(), // a stray space hid the shop's details from its invoices
      'contact': _contactController.text.trim(),
      'cnic': _cnicController.text,
      'ntn': _ntnController.text,
      'address': _addressController.text,
      'type': _shopTypeLabels[_selectedCustomerType] ?? 'Retailer',
      'priceTier': shopTypes[_shopTypeLabels[_selectedCustomerType] ?? 'Retailer'] ?? 'b2r',
      'area': _selectedArea,
      'salesman': _selectedSalesman,
      'salesmanUid': user.uid, // the order screen finds the booker's shops by this too
      'createdAt': FieldValue.serverTimestamp(),
    };

    try {
      // Stored on the phone at once; on a slow signal don't wait for the server.
      final reached = await quickWrite(companyCol('customers').add(newCustomer).then((_) {}), what: 'The new shop');
      forgetBookerShops(); // the invoice form reads the booker's shops again
      khataChanged(); // and so does the Customers tab
      if (!mounted) return;
      _showSnack(reached ? 'Customer added successfully' : 'Customer saved on this phone. It will sync when the signal allows.');

      _formKey.currentState?.reset();
      setState(() {
        _codeController.text = _generateCustomerCode();
        _salesnameController.text = _selectedSalesman ?? '';
        _selectedCustomerType = null;
        _selectedArea = null;
      });
    } catch (e) {
      if (!mounted) return;
      _showSnack('Failed to add customer: $e', error: true);
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  void _showSnack(String message, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: error ? AppColors.redFill : AppColors.navyFill,
        content: Text(message, style: _Tokens.body(color: Colors.white)),
      ),
    );
  }

  // ==================== UI ====================
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _Tokens.bg,
      appBar: AppBar(
        title: Text(
          'Add Customer',
          style: _Tokens.display(size: 18, color: AppColors.text),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        elevation: 0,
      ),
      body: _isLoadingAreas || _isLoadingSalesmen
          ? Center(child: CircularProgressIndicator(color: _Tokens.amber))
          : SingleChildScrollView(
        padding: const EdgeInsets.all(24.0),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Container(
              padding: const EdgeInsets.all(28.0),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _Tokens.border),
                boxShadow: [
                  BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 10, offset: const Offset(0, 4)),
                ],
              ),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Customer details', style: _Tokens.display(size: 20)),
                    const SizedBox(height: 4),
                    Text(
                      'Fill in the fields below to add a new customer.',
                      style: _Tokens.body(color: _Tokens.textSecondary),
                    ),
                    const SizedBox(height: 24),
                    Wrap(
                      runSpacing: 20,
                      spacing: 20,
                      children: [
                        buildDisabledTextField('Customer Code', _codeController),

                        // Salesman: the logged-in booker, not editable
                        buildDisabledTextField('Salesman Name', _salesnameController),

                        buildTextField('Customer Name', _nameController, Icons.person_outline),
                        buildTextField('Customer Contact', _contactController, Icons.call_outlined),
                        buildCnicField(),
                        buildTextField('Customer NTN', _ntnController, Icons.description_outlined),
                        buildTextField('Customer Address', _addressController, Icons.home_outlined),

                        buildDropdownField(
                          'Customer Type',
                          Icons.storefront_outlined,
                          _shopTypeLabels.keys.toList(),
                              (val) => setState(() => _selectedCustomerType = val),
                          _selectedCustomerType,
                        ),

                        buildDropdownField(
                          'Area',
                          Icons.map_outlined,
                          _areaList.isNotEmpty ? _areaList : ['No areas assigned'],
                              (val) => setState(() => _selectedArea = val),
                          _selectedArea,
                        ),
                      ],
                    ),
                    const SizedBox(height: 28),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton(
                        onPressed: _isSubmitting ? null : _submitForm,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.amberFill,
                          disabledBackgroundColor: _Tokens.amber.withOpacity(0.6),
                          elevation: 0,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        child: _isSubmitting
                            ? SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.4, color: _Tokens.navyDark),
                        )
                            : Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.person_add_alt_1, color: _Tokens.navyDark, size: 20),
                            const SizedBox(width: 8),
                            Text(
                              'Add Customer',
                              style: _Tokens.body(size: 15, w: FontWeight.w600, color: _Tokens.navyDark),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ==================== HELPERS ====================
  InputDecoration _decoration(String label, {IconData? icon, bool disabled = false}) {
    return InputDecoration(
      labelText: label,
      labelStyle: _Tokens.body(color: _Tokens.textSecondary),
      prefixIcon: icon != null ? Icon(icon, color: _Tokens.textSecondary, size: 20) : null,
      filled: true,
      fillColor: disabled ? _Tokens.border.withOpacity(0.5) : _Tokens.bg,
      contentPadding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
      counterText: '',
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: _Tokens.border),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: _Tokens.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: _Tokens.amber, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: _Tokens.error),
      ),
    );
  }

  Widget buildTextField(String label, TextEditingController controller, [IconData? icon]) {
    return SizedBox(
      width: 300,
      child: TextFormField(
        controller: controller,
        style: _Tokens.body(),
        decoration: _decoration(label, icon: icon),
        validator: (value) => value == null || value.trim().isEmpty ? 'Enter $label' : null,
      ),
    );
  }

  Widget buildDisabledTextField(String label, TextEditingController controller) {
    return SizedBox(
      width: 300,
      child: TextFormField(
        controller: controller,
        enabled: false,
        style: _Tokens.body(color: _Tokens.textSecondary),
        decoration: _decoration(label, icon: Icons.lock_outline, disabled: true),
      ),
    );
  }

  Widget buildDropdownField(
      String label,
      IconData icon,
      List<String> items,
      void Function(String?) onChanged,
      String? selectedValue,
      ) {
    final isEmpty = items.first == 'No salesmen found' || items.first == 'No areas assigned';
    return SizedBox(
      width: 300,
      child: DropdownButtonFormField<String>(
        isExpanded: true,
        value: selectedValue,
        style: _Tokens.body(color: _Tokens.textPrimary),
        icon: Icon(Icons.keyboard_arrow_down, color: _Tokens.textSecondary),
        decoration: _decoration(label, icon: icon),
        items: items.map((item) => DropdownMenuItem(value: item, child: Text(item))).toList(),
        onChanged: isEmpty ? null : onChanged,
        validator: (value) => value == null ? 'Please select $label' : null,
      ),
    );
  }

  Widget buildCnicField() {
    return SizedBox(
      width: 300,
      child: TextFormField(
        controller: _cnicController,
        keyboardType: TextInputType.number,
        maxLength: 15,
        style: _Tokens.body(),
        decoration: _decoration('Customer CNIC', icon: Icons.badge_outlined).copyWith(
          hintText: '12345-1234567-1',
          hintStyle: _Tokens.body(color: _Tokens.textSecondary.withOpacity(0.6)),
        ),
        inputFormatters: [
          FilteringTextInputFormatter.allow(RegExp(r'[\d-]')),
          _CnicInputFormatter(),
        ],
        validator: (value) {
          final cnicRegex = RegExp(r'^\d{5}-\d{7}-\d{1}$');
          if (value == null || !cnicRegex.hasMatch(value)) {
            return 'Enter valid CNIC (e.g. 12345-1234567-1)';
          }
          return null;
        },
      ),
    );
  }
}

// ==================== CNIC FORMATTER ====================
class _CnicInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    String digitsOnly = newValue.text.replaceAll(RegExp(r'\D'), '');
    String formatted = '';

    if (digitsOnly.length >= 5) {
      formatted += digitsOnly.substring(0, 5) + '-';
      if (digitsOnly.length >= 12) {
        formatted += digitsOnly.substring(5, 12) +
            '-' +
            digitsOnly.substring(12, digitsOnly.length.clamp(12, 13));
      } else if (digitsOnly.length > 5) {
        formatted += digitsOnly.substring(5);
      }
    } else {
      formatted = digitsOnly;
    }

    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}