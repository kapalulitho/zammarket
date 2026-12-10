export default function Advertise({onNavigate}){
  return <section className="hub-page advertise-page">
    <button type="button" className="text-button" onClick={()=>window.history.length>1?window.history.back():onNavigate('Home')}>← Back</button>
    <span className="eyebrow">GROW WITH ZAMNEXUS</span>
    <h1>Advertise with ZamNexus</h1>
    <p className="hub-intro">Put your shop, service or event in front of people who are already looking in your town. Every placement is reviewed by a person before it appears.</p>

    <h2>Ways to be seen</h2>
    <div className="hub-grid">
      <article className="hub-card hub-card-static"><span className="hub-text"><strong>Home page feature</strong><small>Your business at the top of the marketplace for a set period, with a clear label so people know it is promoted.</small></span></article>
      <article className="hub-card hub-card-static"><span className="hub-text"><strong>Category spotlight</strong><small>Appear within the section your customers already browse, such as Food, Property or Services.</small></span></article>
      <article className="hub-card hub-card-static"><span className="hub-text"><strong>Verified business profile</strong><small>A reviewed shop or workplace profile with your location, contact details and published listings.</small></span></article>
    </div>

    <h2>How it works</h2>
    <div className="hub-grid">
      <article className="hub-card hub-card-static"><span className="hub-text"><strong>1. Tell us about your business</strong><small>Create a shop or workplace profile and describe what you offer. It stays private until it is reviewed.</small></span></article>
      <article className="hub-card hub-card-static"><span className="hub-text"><strong>2. Choose where to appear</strong><small>We match your business to the sections and towns where it is most useful to customers.</small></span></article>
      <article className="hub-card hub-card-static"><span className="hub-text"><strong>3. Go live after review</strong><small>A person checks the details. Nothing is published and no payment is taken without your agreement.</small></span></article>
    </div>

    <div className="hub-grid" style={{marginTop:'22px'}}>
      <button type="button" className="hub-card" onClick={()=>onNavigate('Business')}><span className="hub-text"><strong>Open your business</strong><small>Create or update the profile customers will see.</small></span></button>
      <button type="button" className="hub-card" onClick={()=>onNavigate('Safety')}><span className="hub-text"><strong>Send an advertising enquiry</strong><small>Tell us what you sell and where you would like to be seen.</small></span></button>
    </div>

    <p className="hub-intro" style={{marginTop:'18px'}}>Browsing, messaging and posting a standard listing remain free. Paid placements are always agreed in writing first, and an existing subscription never changes price because the marketplace changes its rates.</p>
  </section>;
}
