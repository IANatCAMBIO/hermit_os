// Link Marker: add a class to every link whose host is not the page's.
(function () {
    var here = location.host;
    var links = document.querySelectorAll('a[href]');
    var marked = 0;
    for (var i = 0; i < links.length; i++) {
        var a = links[i];
        if (a.host && a.host !== here) {
            a.classList.add('browser-link-marker');
            marked++;
        }
    }
    console.log('Link Marker: ' + marked + ' external links on ' + location.href);
})();
