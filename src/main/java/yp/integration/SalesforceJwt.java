package yp.integration;

import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.security.PrivateKey;
import java.security.Signature;
import java.util.Base64;

/**
 * Signs the OAuth 2.0 JWT bearer assertion for the Salesforce REST call the connector can't make
 * (a file's data as a stream). Same key, user and app as the connector's JWT login.
 */
public final class SalesforceJwt {

    private static final Base64.Encoder B64 = Base64.getUrlEncoder().withoutPadding();

    private SalesforceJwt() {
    }

    /** RS256-signed assertion, valid for 3 minutes. keystorePath is a classpath resource (JKS or PKCS12). */
    public static String assertion(String consumerKey, String principal, String audience,
            String keystorePath, String storePassword, String alias) throws Exception {
        long exp = System.currentTimeMillis() / 1000L + 180L;
        String claims = "{\"iss\":\"" + json(consumerKey) + "\",\"sub\":\"" + json(principal)
                + "\",\"aud\":\"" + json(audience) + "\",\"exp\":" + exp + "}";
        String input = encode("{\"alg\":\"RS256\"}") + "." + encode(claims);
        Signature signature = Signature.getInstance("SHA256withRSA");
        signature.initSign(privateKey(keystorePath, storePassword, alias));
        signature.update(input.getBytes(StandardCharsets.UTF_8));
        return input + "." + B64.encodeToString(signature.sign());
    }

    private static PrivateKey privateKey(String path, String password, String alias) throws Exception {
        KeyStore store = KeyStore.getInstance(path.toLowerCase().endsWith(".p12") ? "PKCS12" : "JKS");
        ClassLoader loader = Thread.currentThread().getContextClassLoader();
        try (InputStream in = (loader != null ? loader : SalesforceJwt.class.getClassLoader()).getResourceAsStream(path)) {
            if (in == null) {
                throw new IllegalStateException("Keystore not found on the classpath: " + path);
            }
            store.load(in, password.toCharArray());
        }
        return (PrivateKey) store.getKey(alias, password.toCharArray());
    }

    private static String encode(String text) {
        return B64.encodeToString(text.getBytes(StandardCharsets.UTF_8));
    }

    private static String json(String value) {
        return value == null ? "" : value.replace("\\", "\\\\").replace("\"", "\\\"");
    }
}
