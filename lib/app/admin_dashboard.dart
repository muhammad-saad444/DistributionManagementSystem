// The admin panel: a sidebar of pages (a drawer on small screens) and the page that is open.
// The first page is the live dashboard (dashboard_overview.dart).

import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/core/ui/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:an_agency/features/khata/screens/booker_credit_report_screen.dart';
import 'package:an_agency/features/inventory/screens/stock_management.dart';
import 'package:an_agency/features/dsr/screens/user_dsr_report_screen.dart';
import 'package:an_agency/features/invoices/screens/user_invoices.dart';
import 'package:an_agency/features/areas/screens/add_areas.dart';
import 'package:an_agency/features/products/screens/add_product_screen.dart';
import 'package:an_agency/features/company/screens/settings_screen.dart';
import 'package:an_agency/features/customers/screens/allocate_customer.dart';
import 'package:an_agency/features/khata/screens/admin_khata_screen.dart';
import 'package:an_agency/features/crm/screens/admin_crm_screen.dart';
import 'package:an_agency/features/purchasing/screens/purchases_screen.dart';
import 'package:an_agency/features/inventory/screens/warehouses_screen.dart';
import 'package:an_agency/features/hr/screens/hr_screen.dart';
import 'package:an_agency/features/orders/screens/sales_orders_screen.dart';
import 'package:an_agency/features/dashboard/screens/dashboard_overview.dart';
import 'package:an_agency/features/receivables/screens/receivables_screen.dart';
import 'package:an_agency/features/expenses/screens/expenses_screen.dart';
import 'package:an_agency/features/accounts/screens/cashbook_screen.dart';
import 'package:an_agency/features/deliveries/screens/deliveries_screen.dart';
import 'package:an_agency/features/accounts/screens/pnl_screen.dart';
import 'package:an_agency/features/audit/screens/audit_screen.dart';
import 'package:an_agency/features/cheques/screens/cheques_screen.dart';
import 'package:an_agency/features/schemes/screens/schemes_screen.dart';
import 'package:an_agency/features/company/screens/company_profile_screen.dart';
import 'package:an_agency/features/ask_ai/screens/ask_bot.dart';
import 'package:an_agency/features/ask_ai/screens/ask_live.dart';

// Design tokens
class _Tokens {
  static const navy = AppColors.navy;
  static const navyDark = AppColors.navyDark;
  static const amber = AppColors.amber;
  static const bg = AppColors.bg;
}

class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  int _selectedIndex = 0;

  final List<String> menuTitles = [
    "Dashboard",
    "Manage Stock",
    "Purchases",
    "Warehouses",
    "Manage Areas",
    "Add Product",
    "Allocate Customers",
    "Invoices",
    "Sales Orders",
    "Reports",
    "Booker Credits",
    "Khata",
    "CRM",
    "HR",
    "Settings",
    "Receivables",
    "Expenses",
    "Profit & loss",
    "Cash & bank book",
    "Deliveries",
    "Audit log",
    "Cheques",
    "Schemes",
    "Distributor Details",
    "Ask depotOS",
  ];

  // The module each menu item needs (null = always shown). The super admin chooses each company's modules.
  final List<String?> menuModules = [
    null, // Dashboard
    'purchases', // Manage Stock
    'purchases', // Purchases
    'purchases', // Warehouses (part of stock)
    null, // Manage Areas
    null, // Add Product
    null, // Allocate Customers
    null, // Invoices
    'salesorders', // Sales Orders
    'dsr', // Reports (DSR)
    'khata', // Booker Credits
    'khata', // Khata
    'crm', // CRM
    'hr', // HR
    null, // Settings
    'khata', // Receivables (from the khata)
    null, // Expenses (admins only)
    'purchases', // Profit & loss (needs purchase costs)
    null, // Cash & bank book (admins only)
    null, // Deliveries (trips, admins only)
    null, // Audit log and closed books (admins only)
    null, // Cheques from shops (admins only)
    null, // Schemes (trade schemes run on products)
    null, // Distributor Details
    null, // Ask depotOS
  ];

  final List<IconData> menuIcons = [
    Icons.space_dashboard_outlined,
    Icons.inventory_2_outlined,
    Icons.shopping_cart_outlined,
    Icons.warehouse_outlined,
    Icons.map_outlined,
    Icons.add_box_outlined,
    Icons.group_add_outlined,
    Icons.receipt_long_outlined,
    Icons.assignment_outlined,
    Icons.bar_chart_rounded,
    Icons.payments_outlined,
    Icons.menu_book_outlined,
    Icons.storefront_outlined,
    Icons.badge_outlined,
    Icons.settings_outlined,
    Icons.account_balance_wallet_outlined,
    Icons.receipt_outlined,
    Icons.trending_up,
    Icons.account_balance_outlined,
    Icons.local_shipping_outlined,
    Icons.fact_check_outlined,
    Icons.money_outlined,
    Icons.local_offer_outlined,
    Icons.business_outlined,
    Icons.auto_awesome_outlined,
  ];


  /// Opens a page by its menu title (from the dashboard's cards), if this company has it.
  void _openPage(String title) {
    final i = menuTitles.indexOf(title);
    if (i >= 0 && _visibleMenu.contains(i)) setState(() => _selectedIndex = i);
  }

  // The sidebar's sections, by menu index.
  static const _groups = <(String, List<int>)>[
    ('', [0, 24]),
    ('SALES', [7, 8, 19, 9, 10, 11]),
    ('ACCOUNTS', [15, 18, 21, 17, 16, 20]),
    ('STOCK', [1, 2, 3, 5, 22]),
    ('CUSTOMERS', [12, 4, 6]),
    ('TEAM', [13]),
    ('', [23, 14]),
  ];

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final bool isWide = constraints.maxWidth >= 900;

        return Scaffold(
          key: _scaffoldKey,
          backgroundColor: _Tokens.bg,
          drawer: isWide
              ? null
              : Drawer(
                  width: 280,
                  backgroundColor: _Tokens.navy,
                  child: _buildSidebarContent(isCollapsed: false, isDrawer: true),
                ),
          // On a wide screen the sidebar carries the brand and each page has its own title bar.
          appBar: isWide
              ? null
              : AppBar(
                  leading: IconButton(
                    icon: const Icon(Icons.menu_rounded),
                    onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                  ),
                  title: Text(menuTitles[_selectedIndex]),
                ),
          body: Row(
            children: [
              if (isWide)
                SizedBox(
                  width: 248,
                  child: _buildSidebarContent(isCollapsed: false, isDrawer: false),
                ),
              Expanded(
                child: Stack(children: [
                  Positioned.fill(child: _buildBody()),
                  // On the dashboard only: other pages have their own button in this corner.
                  if (_selectedIndex == 0 && _visibleMenu.contains(menuTitles.indexOf('Ask depotOS')))
                    Positioned(right: 12, bottom: 10, child: AskBot(onTap: () => _openPage('Ask depotOS'))),
                ]),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSidebarContent({required bool isCollapsed, required bool isDrawer}) {
    final visible = _visibleMenu.toSet();
    final user = Account.user;
    final who = (user?.name.trim().isNotEmpty ?? false) ? user!.name.trim() : (user?.email ?? 'Admin');
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF0F1C30), _Tokens.navyDark],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
      ),
      child: SafeArea(
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Brand
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 22, 16, 18),
              child: Row(children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(color: _Tokens.amber, borderRadius: BorderRadius.circular(11)),
                  child: const Icon(Icons.local_shipping_rounded, color: Colors.white, size: 21),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('depotOS',
                        style: GoogleFonts.inter(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(Account.companyName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(color: Colors.white60, fontSize: 11.5)),
                  ]),
                ),
              ]),
            ),
            Container(height: 1, margin: const EdgeInsets.symmetric(horizontal: 16), color: Colors.white12),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                children: [
                  for (final g in _groups)
                    if (g.$2.any(visible.contains)) ...[
                      if (g.$1.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 16, 12, 6),
                          child: Text(g.$1,
                              style: GoogleFonts.inter(
                                  color: Colors.white38, fontSize: 10.5, fontWeight: FontWeight.w600, letterSpacing: 1.2)),
                        )
                      else
                        const SizedBox(height: 6),
                      for (final i in g.$2)
                        if (visible.contains(i)) _navItem(i, isDrawer),
                    ],
                ],
              ),
            ),
            // Who is signed in
            Container(
              margin: const EdgeInsets.fromLTRB(12, 0, 12, 14),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: _Tokens.amber.withValues(alpha: 0.2),
                  child: Text(who.isEmpty ? 'A' : who[0].toUpperCase(),
                      style: GoogleFonts.inter(color: _Tokens.amber, fontWeight: FontWeight.w700, fontSize: 13)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(who,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600)),
                    Text(Account.isSuperAdmin ? 'Super admin' : 'Admin',
                        style: GoogleFonts.inter(color: Colors.white54, fontSize: 11)),
                  ]),
                ),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  Widget _navItem(int i, bool isDrawer) {
    final active = _selectedIndex == i;
    final color = active ? Colors.white : Colors.white.withValues(alpha: 0.72);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Material(
        color: active ? Colors.white.withValues(alpha: 0.10) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          hoverColor: Colors.white.withValues(alpha: 0.06),
          onTap: () {
            setState(() => _selectedIndex = i);
            if (isDrawer) Navigator.pop(context);
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 10, 12, 10),
            child: Row(children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: 3,
                height: 18,
                margin: const EdgeInsets.only(right: 11),
                decoration: BoxDecoration(
                  color: active ? _Tokens.amber : Colors.transparent,
                  borderRadius: const BorderRadius.horizontal(right: Radius.circular(3)),
                ),
              ),
              Icon(menuIcons[i], size: 19, color: active ? _Tokens.amber : color),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  menuTitles[i],
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    color: color,
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  // The section of the app each menu item is in (null = everyone). The owner chooses which sections
  // each admin may open (Settings → Users).
  static const List<String?> menuSections = [
    null, // Dashboard
    'stock', // Manage Stock
    'stock', // Purchases
    'stock', // Warehouses
    'customers', // Manage Areas
    'stock', // Add Product
    'customers', // Allocate Customers
    'sales', // Invoices
    'sales', // Sales Orders
    'sales', // Reports
    'sales', // Booker Credits
    'sales', // Khata
    'customers', // CRM
    'team', // HR
    null, // Settings
    'accounts', // Receivables
    'accounts', // Expenses
    'accounts', // Profit & loss
    'accounts', // Cash & bank book
    'sales', // Deliveries
    'accounts', // Audit log
    'accounts', // Cheques
    'stock', // Schemes
    null, // Distributor Details (see _visibleMenu)
    'sales', // Ask depotOS
  ];

  List<int> get _visibleMenu => [
        for (var i = 0; i < menuTitles.length; i++)
          if ((menuModules[i] == null || Account.has(menuModules[i]!)) &&
              // The ACCOUNTS group is a module of its own too.
              (menuSections[i] != 'accounts' || Account.has('accounts')) &&
              (menuSections[i] == null || Account.can(menuSections[i]!)) &&
              // Same admins as its row in Settings, with or without the accounts module.
              (menuTitles[i] != 'Distributor Details' || Account.can('accounts')))
            i,
      ];

  Widget _buildBody() {
    final pages = [
      DashboardOverview(onOpen: _openPage),
      StockAndSalesScreen(),
      const AdminPurchasesScreen(),
      const WarehousesScreen(),
      AddAreaPage(),
      ProductFormScreen(),
      AllocateCustomerPage(),
      ReportsScreen(),
      const AdminSalesOrdersScreen(),
      AdminDSRReportsScreen(),
      const AdminBookerCreditReportScreen(),
      const AdminKhataScreen(),
      const AdminCrmScreen(),
      const AdminHrScreen(),
      AdminSettingsScreen(),
      const ReceivablesScreen(),
      const ExpensesScreen(),
      PnlScreen(onOpen: _openPage),
      const CashBookScreen(),
      const DeliveriesScreen(),
      const AuditLogScreen(),
      const ChequesScreen(),
      const SchemesScreen(),
      const CompanyProfileScreen(inMenu: true),
      const AskLiveScreen(),
    ];
    return pages[_selectedIndex];
  }
}
