// One source of truth for what every part of ZamNexus is for.
//
// These descriptions are customer-facing. Keep them free of implementation
// words such as "backend", "setup", "migration" or "preview mode". When a
// destination cannot yet accept writes, its own page explains that plainly
// in the customer's language.

export const categoryInfo = {
  Explore: {
    label: 'Products',
    page: 'Explore',
    icon: 'bag',
    short: 'Discover products, compare options and connect with sellers.',
    detail:
      'Browse phones, electronics, fashion, home essentials, vehicles and more from sellers across Zambia. Search and filter by category, price, condition and location, save your favourites, and message a seller when you are ready.',
    actions: [
      'Search and filter by category, price and location',
      'View photos, descriptions and availability',
      'Save favourites and contact sellers',
    ],
    cta: 'Browse products',
  },
  Food: {
    label: 'Food & Restaurants',
    page: 'Food',
    icon: 'food',
    short: 'Discover restaurants, explore menus and find food options around you.',
    detail:
      'Find restaurants, local kitchens and meal options by cuisine and town. Open a restaurant profile to see its menu, prices and opening hours, then plan an order or contact the kitchen directly.',
    actions: [
      'Explore restaurants and cuisines',
      'View menus, prices and opening hours',
      'Build an order and contact the restaurant',
    ],
    cta: 'Explore food',
  },
  Property: {
    label: 'Property',
    page: 'Property',
    icon: 'home',
    short: 'Buy, rent and list homes, land and commercial property.',
    detail:
      'Explore houses, apartments, land and commercial spaces for sale or rent. Filter by location, property type, price and bedrooms, view photo galleries, and contact the owner or agent about a property that fits.',
    actions: [
      'Search by purpose, type, area and budget',
      'View photos, property facts and descriptions',
      'Save properties and send enquiries',
    ],
    cta: 'Browse property',
  },
  Stays: {
    label: 'Accommodation',
    page: 'Stays',
    icon: 'home',
    short: 'Find hotels, lodges, guesthouses and short stays.',
    detail:
      'Discover places to stay across Zambia, from city hotels and lodges to guesthouses and short-stay rooms. Compare locations, room options and nightly rates, and send a booking enquiry to the host.',
    actions: [
      'Browse stays by town and budget',
      'Compare rooms and nightly rates',
      'Contact hosts with booking enquiries',
    ],
    cta: 'Find a stay',
  },
  Jobs: {
    label: 'Jobs',
    page: 'Jobs',
    icon: 'briefcase',
    short: 'Find local jobs, advertise vacancies and apply with confidence.',
    detail:
      'Browse full-time, part-time, contract and freelance opportunities from employers across Zambia. Read the role, salary basis, location and closing date, then apply. Employers can publish a vacancy and manage the applications they receive.',
    actions: [
      'Search roles by category, location and salary',
      'Read full role details and deadlines',
      'Apply for a role or advertise a vacancy',
    ],
    cta: 'Browse jobs',
  },
  Events: {
    label: 'Events',
    page: 'Events',
    icon: 'calendar',
    short: 'Discover events, publish your own and manage attendance.',
    detail:
      'Find concerts, conferences, workshops, markets and community gatherings across Zambia. See dates, venues, prices and organiser details, save what interests you, and publish your own event with the information guests need.',
    actions: [
      'Discover events by category and date',
      'View venue, time and ticket details',
      'Publish and manage your own events',
    ],
    cta: 'Discover events',
  },
  Agriculture: {
    label: 'Agriculture',
    page: 'Agriculture',
    icon: 'box',
    short: 'Buy and sell produce, livestock, inputs and farm services.',
    detail:
      'Find crops, livestock, seeds, fertiliser, equipment and agricultural services from farmers and suppliers. Compare quantities, units, prices and locations, and contact the seller directly to agree the details.',
    actions: [
      'Browse produce, inputs and equipment',
      'Compare quantity, unit and price',
      'Contact farmers and suppliers',
    ],
    cta: 'Explore agriculture',
  },
  Digital: {
    label: 'Digital Products',
    page: 'Digital',
    icon: 'laptop',
    short: 'Discover software, templates, courses and digital products.',
    detail:
      'Browse digital products from Zambian creators, including templates, design assets, software, ebooks and online courses. Review what is included and the licence terms, then contact the creator with any questions.',
    actions: [
      'Explore digital products by category',
      'Review contents and licence terms',
      'Contact creators with questions',
    ],
    cta: 'Explore digital products',
  },
  Logistics: {
    label: 'Transport & Logistics',
    page: 'Logistics',
    icon: 'car',
    short: 'Find freight, moving, truck hire and warehousing services.',
    detail:
      'Connect with transport and logistics businesses for freight, cargo, household moving, truck hire and storage. Review service areas and capabilities, then request a quotation for the job you have in mind.',
    actions: [
      'Find providers by service and area',
      'Review capabilities and coverage',
      'Request a quotation',
    ],
    cta: 'Explore logistics',
  },
  Delivery: {
    label: 'Delivery',
    page: 'Delivery',
    icon: 'car',
    short: 'Arrange parcel delivery and connect with couriers.',
    detail:
      'Describe what you need moved, add pickup and destination details, and compare courier services that cover your area. Delivery providers can register their vehicle and service area, and respond to delivery requests.',
    actions: [
      'Create a delivery request',
      'Compare courier services and areas',
      'Register as a courier',
    ],
    cta: 'Plan a delivery',
  },
  Services: {
    label: 'Professional Services',
    page: 'Services',
    icon: 'user',
    short: 'Find skilled professionals and businesses offering services.',
    detail:
      'Discover accountants, lawyers, builders, technicians, designers, tutors and other professionals. Read what each provider offers and where they work, then send an enquiry describing what you need.',
    actions: [
      'Search by service, trade and location',
      'Review provider details and coverage',
      'Send an enquiry or request a quote',
    ],
    cta: 'Find a professional',
  },
  Learning: {
    label: 'Learning',
    page: 'Learning',
    icon: 'book',
    short: 'Find courses, tutors and training to build new skills.',
    detail:
      'Browse courses, tutoring and professional training from providers across Zambia. Compare subjects, formats, locations, schedules and fees, then contact the provider to enrol or ask a question.',
    actions: [
      'Explore courses and tutors',
      'Compare format, schedule and fees',
      'Contact providers to enrol',
    ],
    cta: 'Explore learning',
  },
  Campuses: {
    label: 'Campuses',
    page: 'Campuses',
    icon: 'book',
    short: 'Find student shops, food, services and campus deals.',
    detail:
      'A campus-focused view of products and services near universities and colleges. Browse listings shared by student sellers and nearby businesses, and narrow the results to your campus.',
    actions: [
      'Browse listings by campus',
      'Find student-friendly prices',
      'Contact sellers directly',
    ],
    cta: 'Browse campuses',
  },
  Shops: {
    label: 'Shops & Businesses',
    page: 'Shops',
    icon: 'store',
    short: 'Explore public business and seller profiles.',
    detail:
      'Discover shops and businesses on ZamNexus. View a profile, its location and published listings, then message the business or open an item that interests you.',
    actions: [
      'Browse public business profiles',
      'See a shop’s listings and location',
      'Contact the business',
    ],
    cta: 'Explore shops',
  },
};

// Things people do with an account. Each still has a real destination so the
// More page never turns into a list of bare names.
export const accountInfo = {
  Post: {
    label: 'Post a listing',
    page: 'Post',
    icon: 'plus',
    short: 'Publish a product, property, job, event, service, menu or digital product.',
    detail:
      'Choose what you are posting and ZamNexus opens the right form. You stay in control of the photos, price, location and description that buyers see.',
    actions: ['Choose a listing type', 'Add photos and details', 'Publish or save a draft'],
    cta: 'Start a listing',
    needsAccount: true,
  },
  Messages: {
    label: 'Messages',
    page: 'Messages',
    icon: 'message',
    short: 'Keep every buyer and seller conversation in one inbox.',
    detail:
      'Ask about an item, agree collection or delivery, and keep the whole conversation together. Your messages are private to you and the other person.',
    actions: ['Read and reply to enquiries', 'Start a conversation from a listing', 'Keep contact details private'],
    cta: 'Open messages',
    needsAccount: true,
  },
  Saved: {
    label: 'Saved listings',
    page: 'Saved',
    icon: 'heart',
    short: 'Keep the things you like in one place and come back to them later.',
    detail:
      'Save products while you browse and compare them when you are ready. Your saved list is private to your account.',
    actions: ['Review saved products', 'Compare shortlisted items', 'Message a seller'],
    cta: 'View saved listings',
    needsAccount: true,
  },
  Cart: {
    label: 'Cart',
    page: 'Cart',
    icon: 'bag',
    short: 'Review the products you have chosen before contacting sellers.',
    detail:
      'Adjust quantities, remove items and check prices in one place. Your cart stays with your account so you can finish later.',
    actions: ['Review chosen products', 'Update quantities', 'Continue to an order request'],
    cta: 'Open cart',
    needsAccount: true,
  },
  Orders: {
    label: 'Orders',
    page: 'Orders',
    icon: 'bag',
    short: 'Follow the order requests you have sent to sellers.',
    detail:
      'See what you asked for, who you sent it to and the current state of each request. Payment and delivery arrangements are agreed directly with the seller.',
    actions: ['Review sent requests', 'Check seller responses', 'Return to a listing'],
    cta: 'View orders',
    needsAccount: true,
  },
  'My Listings': {
    label: 'My listings',
    page: 'My Listings',
    icon: 'grid',
    short: 'Manage everything you have published in one place.',
    detail:
      'Edit details, update availability, review interest and close a listing when it is no longer offered.',
    actions: ['Edit your listings', 'Update availability', 'Close or reopen a listing'],
    cta: 'Manage listings',
    needsAccount: true,
  },
  Business: {
    label: 'Business workspace',
    page: 'Business',
    icon: 'box',
    short: 'Run your shop, stock, enquiries and customer conversations.',
    detail:
      'A single workspace for sellers and service businesses: catalogue, inventory, customer enquiries and the details customers see on your public profile.',
    actions: ['Manage your catalogue', 'Track stock and enquiries', 'Update your public profile'],
    cta: 'Open business workspace',
    needsAccount: true,
  },
  Profile: {
    label: 'Profile & privacy',
    page: 'Profile',
    icon: 'user',
    short: 'Control your name, photo and the contact details others can see.',
    detail:
      'Choose what appears publicly and what stays private. Your email address is never shown on a public profile, and you decide whether a phone number is shared.',
    actions: ['Edit your public profile', 'Choose contact visibility', 'Review account security'],
    cta: 'Open profile',
    needsAccount: true,
  },
  'My Activity': {
    label: 'My activity',
    page: 'My Activity',
    icon: 'grid',
    short: 'See your recent searches, saved items and enquiries.',
    detail:
      'A private summary of what you have been exploring, so you can pick up where you left off.',
    actions: ['Review recent activity', 'Return to a listing', 'Clear your history'],
    cta: 'View activity',
    needsAccount: true,
  },
  Notifications: {
    label: 'Notifications',
    page: 'Notifications',
    icon: 'bell',
    short: 'Catch up on replies, enquiries and listing updates.',
    detail:
      'Messages about your listings and conversations arrive here. Open one to go straight to the relevant page.',
    actions: ['Read updates', 'Open the related listing', 'Mark as read'],
    cta: 'Open notifications',
    needsAccount: true,
  },
  Compare: {
    label: 'Compare products',
    page: 'Compare',
    icon: 'grid',
    short: 'Put up to three products side by side before deciding.',
    detail:
      'Compare price, condition, location and description in one view. Comparison is kept for this visit only.',
    actions: ['Review selected products', 'Compare key details', 'Open a listing'],
    cta: 'Compare products',
    needsAccount: false,
  },
};

const trustInfo = {
  Safety: {
    label: 'Safety & reporting',
    page: 'Safety',
    icon: 'shield',
    short: 'Report a concern and get guidance on safer trading.',
    detail:
      'Tell us about a listing, seller or message that seems wrong. Reports are private, and the guidance explains what to check before paying or meeting.',
    actions: ['Report a listing or seller', 'Read safer-trading guidance', 'Review an existing report'],
    cta: 'Open safety centre',
    needsAccount: false,
  },
  Advertise: {
    label: 'Advertise with ZamNexus',
    page: 'Advertise',
    icon: 'spark',
    short: 'Put your business in front of local customers.',
    detail:
      'Promote a shop, service or event on the home page and in relevant sections. Start with an enquiry and we will explain the options.',
    actions: ['Learn about placements', 'Send an advertising enquiry', 'Review audience options'],
    cta: 'Explore advertising',
    needsAccount: false,
  },
  Directory: {
    label: 'All services',
    page: 'Directory',
    icon: 'grid',
    short: 'Every marketplace section and account tool, explained.',
    detail:
      'A complete map of ZamNexus with a short explanation of what each part does and where it leads.',
    actions: ['Jump to any category', 'Understand what each section offers', 'Find account tools'],
    cta: 'Open the guide',
    needsAccount: false,
  },
};

export const moreGroups = [
  {
    title: 'Browse and discover',
    note: 'Open to everyone. No account needed to look around.',
    items: ['Explore', 'Food', 'Property', 'Stays', 'Jobs', 'Events', 'Agriculture', 'Digital', 'Logistics', 'Delivery', 'Services', 'Learning', 'Campuses', 'Shops'].map(
      key => categoryInfo[key]
    ),
  },
  {
    title: 'Take part',
    note: 'Sign in when you are ready to publish, message, save or manage.',
    items: ['Post', 'Messages', 'Saved', 'Cart', 'Orders', 'My Listings', 'Business', 'Profile', 'My Activity', 'Notifications', 'Compare'].map(
      key => accountInfo[key]
    ),
  },
  {
    title: 'Trust and support',
    note: 'Help, safety and ways to grow with ZamNexus.',
    items: ['Safety', 'Advertise', 'Directory'].map(key => trustInfo[key]),
  },
];

export function infoFor(page) {
  return categoryInfo[page] || accountInfo[page] || trustInfo[page] || null;
}

// Compact, tap-friendly groups for the More page. Labels stay short on a phone
// while the full descriptions remain available in `categoryInfo` for section
// headers and other explanatory surfaces.
const compactItem = (page, label, icon) => ({
  ...(infoFor(page) || {}),
  page,
  label,
  icon,
});

export const moreSections = [
  {
    title: 'Marketplace',
    items: [
      compactItem('Explore', 'Shop', 'bag'),
      compactItem('Jobs', 'Jobs', 'briefcase'),
      compactItem('Learning', 'Learning', 'book'),
      compactItem('Agriculture', 'Agriculture', 'box'),
      compactItem('Property', 'Property', 'home'),
      compactItem('Delivery', 'Delivery', 'car'),
      compactItem('Events', 'Events', 'calendar'),
      compactItem('Food', 'Food', 'food'),
      compactItem('Stays', 'Stays', 'home'),
      compactItem('Services', 'Services', 'user'),
      compactItem('Logistics', 'Logistics', 'car'),
      compactItem('Digital', 'Digital', 'laptop'),
      compactItem('Shops', 'Shops', 'store'),
      compactItem('Campuses', 'Campus', 'book'),
    ],
  },
  {
    title: 'Your account',
    items: [
      compactItem('Post', 'Sell', 'plus'),
      compactItem('Messages', 'Messages', 'message'),
      compactItem('Saved', 'Saved', 'heart'),
      compactItem('Cart', 'Cart', 'bag'),
      compactItem('Orders', 'Orders', 'bag'),
      compactItem('My Listings', 'My listings', 'grid'),
      compactItem('Business', 'Business', 'box'),
      compactItem('Profile', 'Profile', 'user'),
      compactItem('My Activity', 'Activity', 'grid'),
      compactItem('Notifications', 'Alerts', 'bell'),
    ],
  },
  {
    title: 'Help and support',
    items: [
      compactItem('Safety', 'Safety', 'shield'),
      compactItem('Advertise', 'Advertise', 'spark'),
    ],
  },
];

export function taglineFor(page) {
  return infoFor(page)?.short || '';
}

export function detailFor(page) {
  return infoFor(page)?.detail || '';
}

export function labelFor(page) {
  return infoFor(page)?.label || page;
}
