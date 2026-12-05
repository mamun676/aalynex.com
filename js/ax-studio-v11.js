/* Studio V11 shell enhancement. No network, storage, data mutation or workflow overrides. */
(function () {
  'use strict';
  const roles = ['creator', 'freelancer'];
  const labels = {
    creator: {home:'Overview',new:'Post / Manage',projects:'My Projects',browse:'Browse Freelancers',chat:'Messages',payment:'Payments',rate:'Rate Freelancer',profile:'Profile',managed:'Managed Editing',contentai:'AI Ideas & Scripts',aisuggest:'AI Ideas & Scripts',analyzer:'AI Channel Analyzer',thumbnail:'AI Thumbnail Maker'},
    freelancer:{home:'Overview',browse:'Browse Projects',ongoing:'Ongoing Work',chat:'Messages',negotiate:'Negotiate',upload:'Upload Work',earnings:'Earnings',profile:'My Profile'}
  };
  function init(role) {
    const p = role[0], screen = document.getElementById('screen-'+role);
    const sidebar = document.getElementById(p+'-sidebar');
    const button = document.getElementById(p+'-hamburger');
    const main = document.getElementById(p+'-main');
    const crumb = document.getElementById(p+'-studio-page');
    if (!screen || !sidebar || !button || !main || !crumb) return;
    function sync() {
      const open = sidebar.classList.contains('mobile-open') && screen.classList.contains('active');
      button.setAttribute('aria-expanded',String(open));
      button.setAttribute('aria-label',open?'Close workspace menu':'Open workspace menu');
      sidebar.inert = !open;
      const page = role === 'creator' ?
        (typeof currentCreatorPage !== 'undefined' ? currentCreatorPage : 'home') :
        (typeof currentFreelancerPage !== 'undefined' ? currentFreelancerPage : 'home');
      const name = labels[role][page] || 'Workspace';
      if (crumb.textContent !== name) crumb.textContent = name;
    }
    const observer = new MutationObserver(sync);
    observer.observe(sidebar,{attributes:true,attributeFilter:['class']});
    observer.observe(screen,{attributes:true,attributeFilter:['class']});
    observer.observe(main,{childList:true});
    screen.addEventListener('click',function(e){
      if (e.target.closest('.bottom-nav .bn-item') && sidebar.classList.contains('mobile-open')) closeSidebar(role);
      if (e.target.closest('.nav-item,.bn-item')) queueMicrotask(sync);
    });
    sidebar.querySelectorAll('.nav-item,.sb-logout').forEach(el=>{
      if (!el.hasAttribute('tabindex')) el.tabIndex=0;
      if (!el.hasAttribute('role')) el.setAttribute('role','button');
      el.addEventListener('keydown',e=>{
        if(e.target===el && (e.key==='Enter'||e.key===' ')){e.preventDefault();el.click();button.focus();}
      });
    });
    document.addEventListener('keydown',e=>{
      if(e.key==='Escape' && screen.classList.contains('active') && sidebar.classList.contains('mobile-open')){
        closeSidebar(role);button.focus();
      }
    });
    sync();
  }
  function start(){roles.forEach(init);}
  if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',start,{once:true});else start();
})();
