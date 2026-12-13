// apps/mac/Tests/OrionAppCoreTests/Canvas/SiteRouteMatcherTests.swift
import Testing
@testable import OrionAppCore

struct SiteRouteMatcherTests {
    private let routes = ["/", "/products", "/products/[id]", "/products/new", "/blog/[...slug]",
                          "/docs/[[...page]]", "/(shop)/cart", "/users/:id/posts", "/files/*"]

    @Test func matchesStaticAndRoot() {
        #expect(SiteRouteMatcher.match(path: "/", routes: routes) == "/")
        #expect(SiteRouteMatcher.match(path: "/products", routes: routes) == "/products")
        #expect(SiteRouteMatcher.match(path: "/products/", routes: routes) == "/products")
    }

    @Test func staticBeatsParameter() {
        #expect(SiteRouteMatcher.match(path: "/products/new", routes: routes) == "/products/new")
        #expect(SiteRouteMatcher.match(path: "/products/gooseneck-kettle", routes: routes) == "/products/[id]")
    }

    @Test func catchAllsNeedTheRightNumberOfSegments() {
        #expect(SiteRouteMatcher.match(path: "/blog/2026/hello", routes: routes) == "/blog/[...slug]")
        #expect(SiteRouteMatcher.match(path: "/blog", routes: routes) == nil)
        #expect(SiteRouteMatcher.match(path: "/docs", routes: routes) == "/docs/[[...page]]")
        #expect(SiteRouteMatcher.match(path: "/docs/a/b", routes: routes) == "/docs/[[...page]]")
    }

    @Test func ignoresGroupsQueriesAndEncoding() {
        #expect(SiteRouteMatcher.match(path: "/cart?step=2#top", routes: routes) == "/(shop)/cart")
        #expect(SiteRouteMatcher.match(path: "/products/caf%C3%A9", routes: routes) == "/products/[id]")
    }

    @Test func supportsColonAndStarRoutes() {
        #expect(SiteRouteMatcher.match(path: "/users/42/posts", routes: routes) == "/users/:id/posts")
        #expect(SiteRouteMatcher.match(path: "/files/a/b.png", routes: routes) == "/files/*")
    }

    @Test func noMatchIsNil() {
        #expect(SiteRouteMatcher.match(path: "/nowhere/at/all", routes: routes) == nil)
        #expect(SiteRouteMatcher.match(path: "/products/1/extra", routes: routes) == nil)
        #expect(SiteRouteMatcher.match(path: "/x", routes: []) == nil)
    }
}
