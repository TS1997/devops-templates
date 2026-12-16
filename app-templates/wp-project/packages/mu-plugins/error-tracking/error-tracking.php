<?php
/**
 * Plugin Name: Error tracking
 * Description: Prints the error-tracking meta tag (ERROR_TRACKING_URL) that the theme's @ts1997/error-tracking reports browser errors with.
 *
 * @package ErrorTracking
 */

use function Env\env;

/**
 * Prints the collector meta tag when the server collects browser errors (monitoring.frontend.enable).
 */
function error_tracking_print_meta() {
	$url = env( 'ERROR_TRACKING_URL' );
	if ( ! $url ) {
		return;
	}

	// The release id with atomic deploys (releases/<id>/public/wp/), for matching regressions.
	$root    = dirname( ABSPATH, 2 );
	$release = 'releases' === basename( dirname( $root ) ) ? basename( $root ) : '';

	printf(
		'<meta name="error-tracking" content="%s" data-environment="%s" data-release="%s">' . "\n",
		esc_attr( $url ),
		esc_attr( WP_ENV ),
		esc_attr( $release )
	);
}

add_action( 'wp_head', 'error_tracking_print_meta', 1 );
